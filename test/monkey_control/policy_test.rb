# frozen_string_literal: true

require "test_helper"
require "monkey_control/policy"
require "monkey_control/snapshot"
require "monkey_control/allowlist"
require "monkey_control/todolist"
require "monkey_control/gem_attribution"
require "monkey_control/owning_gem"

class MonkeyControl::PolicyTest < Minitest::Test
  FakeSpec = Struct.new(:name, :full_gem_path)

  def setup
    @attr = MonkeyControl::GemAttribution.new(
      specs: [
        FakeSpec.new("activesupport", "/gems/activesupport-7.1"),
        FakeSpec.new("activerecord", "/gems/activerecord-7.1"),
        FakeSpec.new("devise", "/gems/devise-4.9"),
        FakeSpec.new("paranoia", "/gems/paranoia-2.6")
      ],
      app_root: "/app"
    )
  end

  def class_entry(name, instance_methods: {}, singleton_methods: {}, ancestors: [])
    MonkeyControl::Snapshot::ClassEntry.new(
      name: name, ancestors: ancestors,
      instance_methods: instance_methods, singleton_methods: singleton_methods
    )
  end

  def policy_for(snapshot, allowlist: MonkeyControl::Allowlist.new, todo: MonkeyControl::Todolist.new)
    owning = MonkeyControl::OwningGem.new(snapshot, @attr)
    MonkeyControl::Policy.new(snapshot: snapshot, allowlist: allowlist, todolist: todo,
      attribution: @attr, owning_gem: owning)
  end

  def test_no_violations_when_all_methods_from_owning_gem
    snap = MonkeyControl::Snapshot.new(classes: {
      "ActiveRecord::Base" => class_entry("ActiveRecord::Base",
        instance_methods: {
          save: ["/gems/activerecord-7.1/lib/persistence.rb", 1],
          create: ["/gems/activerecord-7.1/lib/persistence.rb", 2]
        })
    })
    assert_empty policy_for(snap).violations
  end

  def test_violation_for_unallowed_patch_of_core_class
    snap = MonkeyControl::Snapshot.new(classes: {
      "String" => class_entry("String",
        instance_methods: {
          length: nil, # C-defined: ignored
          blank?: ["/gems/activesupport-7.1/lib/blank.rb", 24]
        })
    })

    violations = policy_for(snap).violations
    assert_equal 1, violations.length
    v = violations.first
    assert_equal "String", v.class_name
    assert_equal :instance_method, v.type
    assert_equal :blank?, v.name
    assert_equal "activesupport", v.source_gem
    assert_equal :violation, v.severity
  end

  def test_allowlist_suppresses_violation
    snap = MonkeyControl::Snapshot.new(classes: {
      "String" => class_entry("String",
        instance_methods: {blank?: ["/gems/activesupport-7.1/lib/blank.rb", 24]})
    })
    allowed = MonkeyControl::Allowlist.new
    allowed.add(gem: "activesupport", class_name: "String", type: :instance_method,
      name: :blank?, source_location: nil)

    assert_empty policy_for(snap, allowlist: allowed).violations
  end

  def test_todolist_produces_warning_not_violation
    snap = MonkeyControl::Snapshot.new(classes: {
      "String" => class_entry("String",
        instance_methods: {
          length: nil, upcase: nil, downcase: nil, # C-defined: owner -> :unknown
          blank?: ["/gems/activesupport-7.1/lib/blank.rb", 24]
        })
    })
    todo = MonkeyControl::Todolist.new
    todo.add(class_name: "String", type: :instance_method, name: :blank?,
      source_gem: "activesupport", source_location: nil)

    violations = policy_for(snap, todo: todo).violations
    assert_equal 1, violations.length
    assert_equal :warning, violations.first.severity
  end

  def test_ancestor_violation
    snap = MonkeyControl::Snapshot.new(classes: {
      "ActiveRecord::Base" => class_entry("ActiveRecord::Base",
        instance_methods: {
          save: ["/gems/activerecord-7.1/lib/persistence.rb", 1]
        },
        ancestors: ["Devise::Models", "ActiveModel::Base", "Object"]),
      "Devise::Models" => class_entry("Devise::Models",
        instance_methods: {something: ["/gems/devise-4.9/lib/models.rb", 1]})
    })

    violations = policy_for(snap).violations
    ancestor_violations = violations.select { |v| v.type == :ancestor }
    devise_v = ancestor_violations.find { |v| v.name == "Devise::Models" }
    refute_nil devise_v
    assert_equal "devise", devise_v.source_gem
  end

  def test_application_methods_are_ignored
    snap = MonkeyControl::Snapshot.new(classes: {
      "String" => class_entry("String",
        instance_methods: {my_helper: ["/app/lib/extensions.rb", 5]})
    })

    assert_empty policy_for(snap).violations
  end

  def test_singleton_method_violation
    snap = MonkeyControl::Snapshot.new(classes: {
      "Date" => class_entry("Date",
        instance_methods: {year: nil, month: nil, day: nil}, # C-defined: owner -> :unknown
        singleton_methods: {parse_with_extras: ["/gems/activesupport-7.1/lib/calc.rb", 80]})
    })

    violations = policy_for(snap).violations
    v = violations.first
    refute_nil v
    assert_equal :singleton_method, v.type
    assert_equal "activesupport", v.source_gem
  end

  def test_unknown_source_gem_produces_violation
    snap = MonkeyControl::Snapshot.new(classes: {
      "String" => class_entry("String",
        instance_methods: {evilled: ["(eval)", 1]})
    })

    violations = policy_for(snap).violations
    refute_empty violations
    assert_equal :unknown, violations.first.source_gem
  end

  def test_self_ancestor_not_a_violation
    # The class itself is listed in ancestors; should not produce a self-violation.
    snap = MonkeyControl::Snapshot.new(classes: {
      "ActiveRecord::Base" => class_entry("ActiveRecord::Base",
        instance_methods: {save: ["/gems/activerecord-7.1/lib/persistence.rb", 1]},
        ancestors: ["Object"])
    })

    violations = policy_for(snap).violations
    refute(violations.any? { |v| v.name == "ActiveRecord::Base" })
  end
end



