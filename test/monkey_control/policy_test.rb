# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class MonkeyControl::PolicyTest < Minitest::Test
  FakeSpec = Struct.new(:name, :full_gem_path)

  AS = "/gems/activesupport-7.1/lib"
  AR = "/gems/activerecord-7.1/lib"

  def setup
    @attribution = MonkeyControl::SourceAttribution.new(
      specs: [
        FakeSpec.new("activesupport", "/gems/activesupport-7.1"),
        FakeSpec.new("activerecord", "/gems/activerecord-7.1"),
        FakeSpec.new("devise", "/gems/devise-4.9"),
        FakeSpec.new("sorbet-runtime", "/gems/sorbet-runtime-0.6")
      ],
      app_root: "/app",
      stdlib_dirs: ["/ruby/lib"]
    )
    # Plain Ruby, as far as these tests are concerned.
    @pristine = snapshot(
      entry("String", instance_methods: {length: nil, upcase: nil}),
      entry("Array", instance_methods: {map: nil}),
      entry("File", instance_methods: {path: nil}, singleton_methods: {exist?: nil, join: nil}),
      entry("Integer", undefined_methods: {singleton_method: [:new]}, resolution_order: {
        instance_method: [["Integer", :instance_method], ["Comparable", :instance_method], ["Object", :instance_method], ["Kernel", :instance_method]],
        singleton_method: [["Integer", :singleton_method], ["Class", :instance_method]]
      }),
      entry("Class", instance_methods: {new: nil}),
      entry("Enumerable", instance_methods: {each_slice: nil}),
      entry("Object", ancestors: ["Kernel"]),
      entry("Comparable"),
      entry("Kernel", instance_methods: {frozen?: nil}),
      entry("SyntaxError", anonymous_mixin_methods: {instance_method: [[:detailed_message, ["/ruby/lib/syntax_suggest/core_ext.rb", 11]]]})
    )
    @constant_files = {
      "ActiveRecord::Base" => "#{AR}/base.rb",
      "ActiveSupport::Tryable" => "#{AS}/try.rb",
      "Devise::Models" => "/gems/devise-4.9/lib/models.rb",
      "FooClass" => "/app/app/models/foo_class.rb",
      "Set" => "/ruby/lib/set.rb"
    }
  end

  def entry(name, instance_methods: {}, singleton_methods: {}, ancestors: [], singleton_ancestors: [], anonymous_mixin_methods: {}, undefined_methods: {}, resolution_order: {}, method_visibilities: {}, visibility_overrides: {})
    MonkeyControl::Snapshot::ClassEntry.new(
      name: name, ancestors: ancestors, singleton_ancestors: singleton_ancestors,
      instance_methods: instance_methods, singleton_methods: singleton_methods,
      anonymous_mixin_methods: anonymous_mixin_methods, undefined_methods: undefined_methods,
      resolution_order: resolution_order, method_visibilities: method_visibilities,
      visibility_overrides: visibility_overrides
    )
  end

  def snapshot(*entries, mixin_actors: {}, method_actors: {})
    MonkeyControl::Snapshot.new(classes: entries.to_h { |e| [e.name, e] },
      mixin_actors: mixin_actors, method_actors: method_actors)
  end

  def violations(*entries, allowlist: MonkeyControl::Allowlist.new, todo: MonkeyControl::Todolist.new,
    excluded_sources: [], mixin_actors: {}, method_actors: {}, **options)
    snap = snapshot(*entries, mixin_actors: mixin_actors, method_actors: method_actors)
    provenance = MonkeyControl::Provenance.new(
      snapshot: snap,
      pristine: MonkeyControl::PristineRuby.new(@pristine),
      attribution: @attribution,
      constant_locator: @constant_files.method(:[])
    )
    MonkeyControl::Policy.new(snapshot: snap, allowlist: allowlist, todolist: todo, provenance: provenance,
      excluded_sources: excluded_sources, **options).violations
  end

  def test_changed_approval_is_a_separate_status_not_a_todo_warning
    @pristine = snapshot(entry("String"))
    old = {"fingerprint" => "prism-ast-v1:#{"a" * 64}", "version" => "1.0", "location" => ["old.rb", 1]}
    current = old.merge("fingerprint" => "prism-ast-v1:#{"b" * 64}", "version" => "2.0")
    tracker = Object.new
    tracker.define_singleton_method(:capture) { |**| current }
    allowed = MonkeyControl::Allowlist.new
    allowed.add(gem: "application", class_name: "String", type: :instance_method, name: :sample,
      source_location: old["location"], implementation: old)
    string = entry("String", instance_methods: {sample: ["/app/patch.rb", 1]})
    assert_empty violations(string, allowlist: allowed)
    changed = violations(string, allowlist: allowed, track_changes: true, implementation: tracker).fetch(0)
    assert_equal :changed, changed.status
    assert_equal :instance_method, changed.type
    assert_equal :warning, changed.severity
    assert_equal old, changed.previous_implementation
    assert_equal current, changed.implementation
    current["fingerprint"] = old["fingerprint"]
    assert_empty violations(string, allowlist: allowed, track_changes: true, implementation: tracker)
    current = {"version" => "3.0", "location" => old["location"], "unavailable" => "missing source"}
    limitations = []
    assert_empty violations(string, allowlist: allowed, track_changes: true, implementation: tracker,
      on_unavailable: ->(_patch, reason) { limitations << reason })
    assert_equal ["missing source"], limitations
  end

  def test_legacy_and_unavailable_fingerprints_are_not_changes_but_can_be_explicitly_refreshed
    @pristine = snapshot(entry("String"))
    allowed = MonkeyControl::Allowlist.new
    allowed.add(gem: "application", class_name: "String", type: :instance_method, name: :sample, source_location: nil)
    string = entry("String", instance_methods: {sample: ["/app/missing.rb", 1]})
    assert_empty violations(string, allowlist: allowed, track_changes: true)
    refreshed = violations(string, allowlist: allowed, track_changes: true, refresh_fingerprints: true).fetch(0)
    assert_equal :refresh, refreshed.status
    assert_nil refreshed.implementation["fingerprint"]
    assert refreshed.implementation["unavailable"]
  end

  def with_colliding_implementations(type = :instance_method)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "patches.rb")
      File.write(path, "def sample; :first; end\ndef sample; :second; end\n")
      @pristine = snapshot(entry("String"))
      @attribution = MonkeyControl::SourceAttribution.new(specs: [], app_root: dir, stdlib_dirs: [])
      sources = [[:sample, [path, 1]], [:sample, [path, 2]]]
      string = entry("String", anonymous_mixin_methods: {type => sources})
      reversed = string.with(anonymous_mixin_methods: {type => sources.reverse})
      yield dir, string, reversed
    end
  end

  def test_shared_approval_identity_has_no_single_implementation_baseline
    %i[instance_method singleton_method].each do |type|
      with_colliding_implementations(type) do |dir, string, reversed|
        disabled = violations(string)
        assert_equal 2, disabled.length
        assert disabled.all? { |patch| patch.implementation.nil? }

        observed = violations(string, track_changes: true).uniq
        assert_equal 1, observed.length
        patch = observed.first
        assert_nil patch.implementation["fingerprint"]
        assert_match(/multiple implementations/, patch.implementation["unavailable"])
        assert_equal patch.implementation, violations(reversed, track_changes: true).uniq.first.implementation

        allowed = MonkeyControl::Allowlist.new
        allowed.add(gem: patch.source_gem, class_name: patch.class_name, type: patch.type, name: patch.name,
          source_location: patch.source_location, implementation: patch.implementation)
        allowed.save(File.join(dir, "allowed"), ruby_version: RUBY_VERSION, rails_version: nil)
        allowed = MonkeyControl::Allowlist.load(File.join(dir, "allowed"))
        assert_empty violations(string, allowlist: allowed, track_changes: true)
        assert_empty violations(reversed, allowlist: allowed, track_changes: true)
      end
    end
  end

  def test_existing_fingerprint_does_not_flag_colliding_anonymous_definitions_as_changes
    with_colliding_implementations do |_dir, string, reversed|
      source = string.anonymous_mixin_methods.fetch(:instance_method).first
      single = string.with(anonymous_mixin_methods: {instance_method: [source]})
      patch = violations(single, track_changes: true).fetch(0)
      assert patch.implementation["fingerprint"]
      allowed = MonkeyControl::Allowlist.new
      allowed.add(gem: patch.source_gem, class_name: patch.class_name, type: patch.type, name: patch.name,
        source_location: patch.source_location, implementation: patch.implementation)

      limitations = []
      assert_empty violations(string, allowlist: allowed, track_changes: true,
        on_unavailable: ->(_patch, reason) { limitations << reason })
      assert limitations.any? { |reason| reason.include?("multiple implementations") }
      refreshed = violations(string, allowlist: allowed, track_changes: true, refresh_fingerprints: true).uniq.fetch(0)
      assert_nil refreshed.implementation["fingerprint"]
      assert_equal refreshed.implementation,
        violations(reversed, allowlist: allowed, track_changes: true, refresh_fingerprints: true).uniq.fetch(0).implementation
    end
  end

  def labels(list)
    list.map { |v| [v.class_name, v.type, v.name, v.source_gem] }
  end

  def test_plain_ruby_is_not_a_patch
    assert_empty violations(entry("String", instance_methods: {length: nil, upcase: nil}))
  end

  def test_visibility_changes_are_unknown_and_destination_specific
    @pristine = snapshot(entry("String", instance_methods: {length: nil},
      method_visibilities: {instance_method: {length: :public}}))
    string = entry("String", instance_methods: {length: nil},
      method_visibilities: {instance_method: {length: :private}})

    assert_equal [["String", :instance_method_visibility_private, :length, "unknown"]], labels(violations(string))
    allowed = MonkeyControl::Allowlist.new
    allowed.add(gem: "unknown", class_name: "String", type: :instance_method_visibility_private,
      name: :length, source_location: nil)
    assert_empty violations(string, allowlist: allowed)
    protected_string = string.with(method_visibilities: {instance_method: {length: :protected}})
    assert_equal [:instance_method_visibility_protected], violations(protected_string, allowlist: allowed).map(&:type)
    todo = MonkeyControl::Todolist.new
    todo.add(class_name: "String", type: :instance_method_visibility_private, name: :length,
      source_gem: "unknown", source_location: nil)
    assert_equal [:warning], violations(string, todo: todo).map(&:severity)
    assert_empty violations(string, excluded_sources: ["unknown"])
  end

  def test_redefined_methods_are_not_also_reported_as_visibility_changes
    @pristine = snapshot(entry("String", instance_methods: {length: nil},
      method_visibilities: {instance_method: {length: :public}}))
    string = entry("String", instance_methods: {length: ["#{AS}/length.rb", 1]},
      method_visibilities: {instance_method: {length: :private}})

    assert_equal [["String", :instance_method, :length, "activesupport"]], labels(violations(string))
    allowed = MonkeyControl::Allowlist.new
    allowed.add(gem: "activesupport", class_name: "String", type: :instance_method, name: :length, source_location: nil)
    assert_empty violations(string, allowlist: allowed)
  end

  def test_visibility_changes_of_inherited_methods_compare_with_the_inherited_visibility
    @pristine = snapshot(
      entry("Kernel", instance_methods: {frozen?: nil}, method_visibilities: {instance_method: {frozen?: :public}}),
      entry("String")
    )
    override = {instance_method: {frozen?: [["Kernel", :instance_method]]}}
    string = entry("String", method_visibilities: {instance_method: {frozen?: :private}}, visibility_overrides: override)
    unchanged = entry("String", method_visibilities: {instance_method: {frozen?: :public}}, visibility_overrides: override)
    # Classes absent from pristine Ruby own their inherited methods' visibility.
    gem_class = entry("ActiveRecord::Base", method_visibilities: {instance_method: {frozen?: :private}},
      visibility_overrides: override)

    assert_equal [["String", :instance_method_visibility_private, :frozen?, "unknown"]], labels(violations(string))
    assert_empty violations(unchanged)
    assert_empty violations(gem_class)
  end

  def test_visibility_changes_through_overridden_ancestors_compare_with_plain_ruby
    @pristine = snapshot(
      entry("Kernel", instance_methods: {frozen?: nil}, method_visibilities: {instance_method: {frozen?: :public}}),
      entry("Object"), entry("String")
    )
    origins = [["Object", :instance_method], ["Kernel", :instance_method]]
    object = entry("Object", method_visibilities: {instance_method: {frozen?: :private}},
      visibility_overrides: {instance_method: {frozen?: [["Kernel", :instance_method]]}})
    string = entry("String", method_visibilities: {instance_method: {frozen?: :protected}},
      visibility_overrides: {instance_method: {frozen?: origins}})

    assert_equal [["Object", :instance_method_visibility_private, :frozen?, "unknown"],
      ["String", :instance_method_visibility_protected, :frozen?, "unknown"]], labels(violations(object, string))
  end

  def test_visibility_changes_of_methods_plain_ruby_lacks_compare_with_the_inherited_visibility
    object = entry("Object", instance_methods: {try: ["#{AS}/try.rb", 1]},
      method_visibilities: {instance_method: {try: :public}})
    override = {instance_method: {try: [["Object", :instance_method]]}}
    string = entry("String", instance_methods: {length: nil, upcase: nil},
      method_visibilities: {instance_method: {try: :private}}, visibility_overrides: override)
    unchanged = string.with(method_visibilities: {instance_method: {try: :public}})

    assert_includes labels(violations(object, string)), ["String", :instance_method_visibility_private, :try, "unknown"]
    assert_equal [["Object", :instance_method, :try, "activesupport"]], labels(violations(object, unchanged))
  end

  def test_singleton_visibility_changes_do_not_approve_instance_visibility
    @pristine = snapshot(entry("String", singleton_methods: {new: nil},
      method_visibilities: {singleton_method: {new: :public}}))
    string = entry("String", singleton_methods: {new: nil},
      method_visibilities: {singleton_method: {new: :private}})
    assert_equal [["String", :singleton_method_visibility_private, :new, "unknown"]], labels(violations(string))
    assert_nil violations(string).first.source_location
  end

  def test_gem_class_spread_over_several_files_of_the_gem_is_not_a_patch
    assert_empty violations(entry("ActiveRecord::Base",
      instance_methods: {save: ["#{AR}/persistence.rb", 1], valid?: ["#{AR}/validations.rb", 9]}))
  end

  def test_gem_method_on_core_class_is_a_patch
    result = violations(entry("String", instance_methods: {length: nil, upcase: nil, blank?: ["#{AS}/blank.rb", 24]}))

    assert_equal [["String", :instance_method, :blank?, "activesupport"]], labels(result)
    assert_equal :violation, result.first.severity
    assert_equal ["#{AS}/blank.rb", 24], result.first.source_location
  end

  def test_application_method_on_core_class_is_a_patch
    result = violations(entry("Array", instance_methods: {map: nil, sum_squares: ["/app/config/application.rb", 3]}))

    assert_equal [["Array", :instance_method, :sum_squares, "application"]], labels(result)
  end

  def test_application_methods_on_application_class_are_not_patches
    assert_empty violations(entry("FooClass",
      instance_methods: {bar: ["/app/app/models/foo_class.rb", 2], baz: ["/app/lib/foo_ext.rb", 1]}))
  end

  def test_redefining_a_core_method_is_a_patch
    result = violations(entry("String", instance_methods: {length: nil, upcase: ["#{AS}/upcase.rb", 1]}))

    assert_equal [["String", :instance_method, :upcase, "activesupport"]], labels(result)
  end

  def test_new_native_method_on_core_class_is_a_native_extension_patch
    result = violations(entry("Array", instance_methods: {map: nil, to_json: nil}))

    assert_equal [["Array", :instance_method, :to_json, "native-extension"]], labels(result)
  end

  def test_native_methods_of_a_gem_class_belong_to_the_gem
    assert_empty violations(entry("ActiveRecord::Base", instance_methods: {fast_path: nil}))
  end

  def test_application_method_on_gem_class_is_a_patch
    result = violations(entry("ActiveRecord::Base",
      singleton_methods: {where: ["#{AR}/querying.rb", 1], app_scope: ["/app/config/initializers/ar.rb", 4]}))

    assert_equal [["ActiveRecord::Base", :singleton_method, :app_scope, "application"]], labels(result)
  end

  def test_stdlib_method_on_core_class_is_a_patch
    result = violations(entry("Array", instance_methods: {map: nil, to_set: ["/ruby/lib/set.rb", 10]}))

    assert_equal [["Array", :instance_method, :to_set, "ruby-stdlib"]], labels(result)
  end

  def test_untraceable_code_is_always_a_patch
    result = violations(entry("String", instance_methods: {length: nil, upcase: nil, evilled: ["(eval)", 1]}))

    assert_equal [["String", :instance_method, :evilled, "unknown"]], labels(result)
  end

  def test_foreign_mixin_is_a_patch
    result = violations(
      entry("ActiveRecord::Base", ancestors: ["Devise::Models"]),
      entry("Devise::Models")
    )

    assert_equal [["ActiveRecord::Base", :ancestor, "Devise::Models", "devise"]], labels(result)
  end

  def test_mixin_made_by_the_class_owner_is_not_a_patch
    result = violations(
      entry("ActiveRecord::Base", ancestors: ["ActiveSupport::Tryable"]),
      entry("ActiveSupport::Tryable"),
      mixin_actors: {["ActiveRecord::Base", :ancestor, "ActiveSupport::Tryable"] => ["#{AR}/integration.rb"]}
    )

    assert_empty result
  end

  def test_mixin_made_by_another_source_remains_a_patch
    result = violations(
      entry("ActiveRecord::Base", ancestors: ["ActiveSupport::Tryable"]),
      entry("ActiveSupport::Tryable"),
      mixin_actors: {["ActiveRecord::Base", :ancestor, "ActiveSupport::Tryable"] => ["#{AS}/integration.rb"]}
    )

    assert_equal [["ActiveRecord::Base", :ancestor, "ActiveSupport::Tryable", "activesupport"]], labels(result)
  end

  def test_foreign_mixin_actor_is_not_hidden_by_an_owner_mixin_call
    result = violations(
      entry("ActiveRecord::Base", ancestors: ["ActiveSupport::Tryable"]),
      entry("ActiveSupport::Tryable"),
      mixin_actors: {
        ["ActiveRecord::Base", :ancestor, "ActiveSupport::Tryable"] => [
          "#{AR}/integration.rb", "#{AS}/later.rb"
        ]
      }
    )

    assert_equal [["ActiveRecord::Base", :ancestor, "ActiveSupport::Tryable", "activesupport"]], labels(result)
  end

  SORBET = "/gems/sorbet-runtime-0.6/lib"

  def sig_wrapper(declaration, wrappers: ["#{SORBET}/class_utils.rb"])
    {path: wrappers.last, declaration: declaration, wrappers: wrappers}
  end

  def test_sig_wrapper_on_a_method_the_owner_declared_is_not_a_patch
    result = violations(
      entry("ActiveRecord::Base", instance_methods: {typed: ["#{SORBET}/methods.rb", 42]}),
      method_actors: {["ActiveRecord::Base", :instance_method, :typed] => sig_wrapper("#{AR}/typed.rb")}
    )

    assert_empty result
  end

  def test_sig_wrapper_is_attributed_to_the_declaring_gem
    result = violations(
      entry("String", instance_methods: {length: nil, upcase: nil, typed: ["#{SORBET}/methods.rb", 42]}),
      method_actors: {["String", :instance_method, :typed] => sig_wrapper("#{AS}/typed.rb")}
    )

    assert_equal [["String", :instance_method, :typed, "activesupport"]], labels(result)
  end

  def test_wrapper_chain_including_another_source_is_attributed_by_location
    result = violations(
      entry("ActiveRecord::Base", instance_methods: {typed: ["#{SORBET}/methods.rb", 42]}),
      method_actors: {["ActiveRecord::Base", :instance_method, :typed] =>
        sig_wrapper("#{AR}/typed.rb", wrappers: ["#{SORBET}/class_utils.rb", "#{AS}/rewrap.rb"])}
    )

    assert_equal [["ActiveRecord::Base", :instance_method, :typed, "sorbet-runtime"]], labels(result)
  end

  def test_wrapper_without_declaration_evidence_is_attributed_by_location
    result = violations(
      entry("ActiveRecord::Base", instance_methods: {typed: ["#{SORBET}/methods.rb", 42]}),
      method_actors: {["ActiveRecord::Base", :instance_method, :typed] => {path: "#{SORBET}/class_utils.rb"}}
    )

    assert_equal [["ActiveRecord::Base", :instance_method, :typed, "sorbet-runtime"]], labels(result)
  end

  # The copier is often a shared helper (class_attribute) acting for the owner.
  def test_copy_of_an_owner_method_keeps_its_location_attribution
    result = violations(
      entry("ActiveRecord::Base", instance_methods: {original: ["#{AR}/base.rb", 3], alias_name: ["#{AR}/base.rb", 3]}),
      method_actors: {["ActiveRecord::Base", :instance_method, :alias_name] => {path: "#{AS}/alias.rb", copy: true}}
    )

    assert_empty result
  end

  def test_native_method_is_attributed_to_the_source_that_copied_it
    result = violations(
      entry("String", instance_methods: {length: nil, upcase: nil, old_length: nil}),
      method_actors: {["String", :instance_method, :old_length] => {path: "#{AS}/alias.rb", copy: true}}
    )

    assert_equal [["String", :instance_method, :old_length, "activesupport"]], labels(result)
  end

  def test_core_frames_are_not_copier_or_declarer_evidence
    result = violations(
      entry("String", instance_methods: {length: nil, upcase: nil, copied: nil, typed: ["#{SORBET}/methods.rb", 42]}),
      method_actors: {
        ["String", :instance_method, :copied] => {path: "<internal:kernel>", copy: true},
        ["String", :instance_method, :typed] => sig_wrapper("<internal:kernel>")
      }
    )

    assert_equal [["String", :instance_method, :copied, "native-extension"], ["String", :instance_method, :typed, "sorbet-runtime"]],
      labels(result).sort
  end

  # Methods a native extension defines while being required are recorded with
  # whoever required it, which says nothing about who wrote them.
  def test_native_method_defined_outside_a_copy_call_keeps_native_attribution
    result = violations(
      entry("String", instance_methods: {length: nil, upcase: nil, fast_length: nil}),
      method_actors: {["String", :instance_method, :fast_length] => {path: "#{AS}/loader.rb"}}
    )

    assert_equal [["String", :instance_method, :fast_length, "native-extension"]], labels(result)
  end

  def test_sig_wrapper_restored_to_the_declared_method_is_not_a_patch
    result = violations(
      entry("ActiveRecord::Base", instance_methods: {typed: ["#{AR}/typed.rb", 7]}),
      method_actors: {["ActiveRecord::Base", :instance_method, :typed] => sig_wrapper("#{AR}/typed.rb",
        wrappers: ["#{SORBET}/class_utils.rb", "#{SORBET}/class_utils.rb"]).merge(copy: true)}
    )

    assert_empty result
  end

  def test_anonymous_mixin_method_ignores_the_class_method_actor
    result = violations(
      entry("ActiveRecord::Base",
        instance_methods: {typed: ["#{SORBET}/methods.rb", 42]},
        anonymous_mixin_methods: {instance_method: [[:typed, ["#{SORBET}/methods.rb", 42]]]}),
      method_actors: {["ActiveRecord::Base", :instance_method, :typed] => sig_wrapper("#{AR}/typed.rb")}
    )

    assert_equal [["ActiveRecord::Base", :instance_method, :typed, "sorbet-runtime"]], labels(result)
  end

  def test_gem_mixin_into_core_class_is_a_patch
    result = violations(entry("Object", ancestors: ["ActiveSupport::Tryable", "Kernel"]))

    assert_equal [["Object", :ancestor, "ActiveSupport::Tryable", "activesupport"]], labels(result)
  end

  def test_only_the_exact_framework_wired_mixins_are_exempt
    @constant_files["ApplicationHelper"] = "/app/app/helpers/application_helper.rb"
    @constant_files["Other::HelperMethods"] = "#{AR}/helpers.rb"
    wired = [["ActiveRecord::Base", "ApplicationHelper"]]
    result = violations(
      entry("ActiveRecord::Base", ancestors: ["ApplicationHelper"], singleton_ancestors: ["ApplicationHelper"]),
      entry("Other::HelperMethods", ancestors: ["ApplicationHelper", "Devise::Models"]),
      wired_mixins: wired
    )

    assert_equal [
      ["ActiveRecord::Base", :singleton_ancestor, "ApplicationHelper", "application"],
      ["Other::HelperMethods", :ancestor, "ApplicationHelper", "application"],
      ["Other::HelperMethods", :ancestor, "Devise::Models", "devise"]
    ], labels(result).sort
  end

  def test_core_mixins_are_not_patches
    assert_empty violations(entry("ActiveRecord::Base", ancestors: ["Comparable"]))
  end

  def test_application_class_may_mix_in_anything
    assert_empty violations(entry("FooClass", ancestors: ["Devise::Models"]))
  end

  def test_allowlist_suppresses_patch
    allowed = MonkeyControl::Allowlist.new
    allowed.add(gem: "application", class_name: "Array", type: :instance_method, name: :sum_squares, source_location: nil)

    assert_empty violations(entry("Array", instance_methods: {map: nil, sum_squares: ["/app/x.rb", 1]}), allowlist: allowed)
  end

  def test_todolist_downgrades_to_warning
    todo = MonkeyControl::Todolist.new
    todo.add(class_name: "String", type: :instance_method, name: :blank?, source_gem: "activesupport", source_location: nil)

    result = violations(entry("String", instance_methods: {length: nil, upcase: nil, blank?: ["#{AS}/blank.rb", 24]}), todo: todo)

    assert_equal [:warning], result.map(&:severity)
  end

  def test_patches_from_excluded_sources_are_ignored
    string = entry("String", instance_methods: {length: nil, upcase: nil, squish: ["#{AS}/string.rb", 1]})
    refute_empty violations(string)
    assert_empty violations(string, excluded_sources: ["activesupport"])
  end

  def test_gem_including_an_anonymous_module_into_a_core_class_is_a_patch
    string = entry("String", instance_methods: {length: nil, upcase: nil},
      anonymous_mixin_methods: {instance_method: [[:foo, ["#{AS}/string.rb", 3]]]})
    assert_equal [["String", :instance_method, :foo, "activesupport"]], labels(violations(string))
  end

  def test_gem_extending_a_core_class_with_an_anonymous_module_is_a_patch
    string = entry("String", instance_methods: {length: nil, upcase: nil},
      anonymous_mixin_methods: {singleton_method: [[:foo, ["#{AS}/string.rb", 3]]]})
    assert_equal [["String", :singleton_method, :foo, "activesupport"]], labels(violations(string))
  end

  def test_gem_prepending_an_anonymous_override_to_a_core_class_is_a_patch
    string = entry("String", instance_methods: {length: nil, upcase: nil},
      anonymous_mixin_methods: {instance_method: [[:upcase, ["#{AS}/string.rb", 3]]]})
    assert_equal [["String", :instance_method, :upcase, "activesupport"]], labels(violations(string))
  end

  def test_anonymous_mixins_of_application_classes_are_not_patches
    model = entry("FooClass", instance_methods: {bar: ["/app/app/models/foo_class.rb", 2]},
      anonymous_mixin_methods: {instance_method: [[:name, ["#{AR}/attribute_methods.rb", 9]]]})
    assert_empty violations(model)
  end

  def test_gem_generated_methods_on_application_classes_are_not_patches
    model = entry("FooClass", instance_methods: {bar: ["/app/app/models/foo_class.rb", 2]},
      singleton_methods: {active: ["#{AR}/enum.rb", 40]})
    assert_empty violations(model)
  end

  def test_anonymous_mixins_plain_ruby_has_are_not_patches
    error = entry("SyntaxError",
      anonymous_mixin_methods: {instance_method: [[:detailed_message, ["/ruby/lib/syntax_suggest/core_ext.rb", 11]]]})
    assert_empty violations(error)
  end

  def test_shadowed_anonymous_definitions_are_judged_too
    base = entry("ActiveRecord::Base", instance_methods: {save: ["#{AR}/base.rb", 5]},
      anonymous_mixin_methods: {instance_method: [[:foo, ["#{AR}/wrap.rb", 1]], [:foo, ["/app/config/initializers/foo.rb", 2]]]})
    assert_equal [["ActiveRecord::Base", :instance_method, :foo, "application"]], labels(violations(base))
  end

  def test_approving_an_include_does_not_approve_extending_with_the_same_module
    allowed = MonkeyControl::Allowlist.new
    allowed.add(gem: "devise", class_name: "ActiveRecord::Base", type: :ancestor, name: "Devise::Models", source_location: nil)
    base = entry("ActiveRecord::Base", ancestors: ["Devise::Models"], singleton_ancestors: ["Devise::Models"])

    result = violations(base, allowlist: allowed)

    assert_equal [["ActiveRecord::Base", :singleton_ancestor, "Devise::Models", "devise"]], labels(result)
  end

  def test_removed_or_undefined_plain_ruby_methods_are_reported_as_unknown
    result = violations(entry("File", singleton_methods: {join: nil}))

    assert_equal [["File", :removed_instance_method, :path, "unknown"], ["File", :removed_singleton_method, :exist?, "unknown"]],
      labels(result)
    assert_nil result.first.source_location
  end

  def test_newly_undefined_inherited_methods_are_reported_but_plain_ruby_undefinitions_are_not
    result = violations(entry("Integer", undefined_methods: {instance_method: [:frozen?], singleton_method: [:new]}))

    assert_equal [["Integer", :removed_instance_method, :frozen?, "unknown"]], labels(result)
  end

  def test_undefining_a_method_the_class_did_not_have_in_plain_ruby_is_not_a_removal
    # Object#with appeared during boot; Enumerable#each_slice is plain Ruby,
    # but Integer only gains Enumerable during boot.
    result = violations(entry("Integer", ancestors: ["Enumerable"], undefined_methods: {instance_method: [:with, :each_slice]}))

    assert_empty labels(result).select { |_class, type| type == :removed_instance_method }
  end

  def test_removal_is_graded_like_any_other_patch
    allowed = MonkeyControl::Allowlist.new
    allowed.add(gem: "unknown", class_name: "File", type: :removed_instance_method, name: :path, source_location: nil)
    todo = MonkeyControl::Todolist.new
    todo.add(class_name: "File", type: :removed_singleton_method, name: :exist?, source_gem: "unknown", source_location: nil)

    result = violations(entry("File", singleton_methods: {join: nil}), allowlist: allowed, todo: todo)

    assert_equal [[["File", :removed_singleton_method, :exist?, "unknown"], :warning]], result.map { |v| [labels([v]).first, v.severity] }
  end
end
