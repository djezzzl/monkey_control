# frozen_string_literal: true

require "test_helper"
require "monkey_control/owning_gem"
require "monkey_control/snapshot"
require "monkey_control/gem_attribution"

class MonkeyControl::OwningGemTest < Minitest::Test
  FakeSpec = Struct.new(:name, :full_gem_path)

  def setup
    @attr = MonkeyControl::GemAttribution.new(
      specs: [
        FakeSpec.new("activerecord", "/gems/activerecord-7.1"),
        FakeSpec.new("devise", "/gems/devise-4.9")
      ],
      app_root: "/app"
    )
  end

  def make_class(name, instance_methods:, singleton_methods: {}, ancestors: [])
    MonkeyControl::Snapshot::ClassEntry.new(
      name: name,
      ancestors: ancestors,
      instance_methods: instance_methods,
      singleton_methods: singleton_methods
    )
  end

  def test_majority_wins
    klass = make_class("ActiveRecord::Base",
      instance_methods: {
        save: ["/gems/activerecord-7.1/lib/persistence.rb", 1],
        create: ["/gems/activerecord-7.1/lib/persistence.rb", 2],
        paranoid?: ["/gems/devise-4.9/lib/paranoia.rb", 50]
      })
    snap = MonkeyControl::Snapshot.new(classes: {"ActiveRecord::Base" => klass})

    inferrer = MonkeyControl::OwningGem.new(snap, @attr)
    assert_equal "activerecord", inferrer.for("ActiveRecord::Base")
  end

  def test_all_unknown_returns_unknown
    klass = make_class("String",
      instance_methods: {length: nil, chars: nil})
    snap = MonkeyControl::Snapshot.new(classes: {"String" => klass})

    inferrer = MonkeyControl::OwningGem.new(snap, @attr)
    assert_equal :unknown, inferrer.for("String")
  end

  def test_zero_methods_returns_unknown
    klass = make_class("EmptyError",
      instance_methods: {}, singleton_methods: {})
    snap = MonkeyControl::Snapshot.new(classes: {"EmptyError" => klass})

    inferrer = MonkeyControl::OwningGem.new(snap, @attr)
    assert_equal :unknown, inferrer.for("EmptyError")
  end

  def test_includes_singleton_methods_in_vote
    klass = make_class("ActiveRecord::Base",
      instance_methods: {paranoid?: ["/gems/devise-4.9/lib/paranoia.rb", 50]},
      singleton_methods: {
        find_by: ["/gems/activerecord-7.1/lib/finder.rb", 1],
        where: ["/gems/activerecord-7.1/lib/finder.rb", 2]
      })
    snap = MonkeyControl::Snapshot.new(classes: {"ActiveRecord::Base" => klass})

    inferrer = MonkeyControl::OwningGem.new(snap, @attr)
    assert_equal "activerecord", inferrer.for("ActiveRecord::Base")
  end

  def test_caches_result
    klass = make_class("X", instance_methods: {y: ["/gems/devise-4.9/x.rb", 1]})
    snap = MonkeyControl::Snapshot.new(classes: {"X" => klass})

    inferrer = MonkeyControl::OwningGem.new(snap, @attr)
    assert_same inferrer.for("X"), inferrer.for("X")
  end

  def test_unknown_class_returns_unknown
    snap = MonkeyControl::Snapshot.new(classes: {})
    inferrer = MonkeyControl::OwningGem.new(snap, @attr)
    assert_equal :unknown, inferrer.for("Nope")
  end
end

