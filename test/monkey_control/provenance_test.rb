# frozen_string_literal: true

require "test_helper"

class MonkeyControl::ProvenanceTest < Minitest::Test
  FakeSpec = Struct.new(:name, :full_gem_path)
  Source = MonkeyControl::Source

  def entry(name, instance_methods: {})
    MonkeyControl::Snapshot::ClassEntry.new(name: name, ancestors: [], instance_methods: instance_methods, singleton_methods: {})
  end

  def provenance(entries, constant_files: {}, pristine: [entry("Array", instance_methods: {map: nil})])
    to_snapshot = ->(list) { MonkeyControl::Snapshot.new(classes: list.to_h { |e| [e.name, e] }) }
    MonkeyControl::Provenance.new(
      snapshot: to_snapshot.call(entries),
      pristine: MonkeyControl::PristineRuby.new(to_snapshot.call(pristine)),
      attribution: MonkeyControl::SourceAttribution.new(
        specs: [FakeSpec.new("json", "/gems/json-2.9"), FakeSpec.new("nokogiri", "/gems/nokogiri-1.16")],
        app_root: "/app", stdlib_dirs: ["/ruby/lib"]
      ),
      constant_locator: constant_files.method(:[])
    )
  end

  def test_class_known_to_plain_ruby_is_owned_by_core
    assert_equal Source::CORE, provenance([], constant_files: {"Array" => "/app/x.rb"}).owner_of("Array")
  end

  def test_class_is_owned_by_the_file_first_defining_its_constant
    p = provenance([entry("Foo")], constant_files: {"Foo" => "/app/app/models/foo.rb"})
    assert_equal Source::APPLICATION, p.owner_of("Foo")
  end

  def test_constant_created_in_c_falls_back_to_enclosing_namespace
    p = provenance([entry("JSON::Ext::Generator")], constant_files: {"JSON" => "/gems/json-2.9/lib/json.rb"})
    assert_equal Source.gem("json"), p.owner_of("JSON::Ext::Generator")
  end

  def test_explicit_gem_ownership_wins_over_an_application_namespace
    p = provenance([entry("ReviewApp"), entry("ReviewApp::Client")],
      constant_files: {
        "ReviewApp" => "/app/lib/review_app.rb",
        "ReviewApp::Client" => "/gems/nokogiri-1.16/client.rb"
      })
    assert_equal Source.gem("nokogiri"), p.owner_of("ReviewApp::Client")
    assert_equal Source::APPLICATION,
      p.method_source("ReviewApp::Client", :instance_method, :patched, ["/app/config/initializers/patch.rb", 1])
  end

  def test_top_level_constant_created_in_c_falls_back_to_dominant_method_source
    p = provenance([entry("Pathname", instance_methods: {
      join: ["/ruby/lib/pathname.rb", 1], find: ["/ruby/lib/pathname.rb", 9], sub: nil
    })])
    assert_equal Source::STDLIB, p.owner_of("Pathname")
  end

  def test_class_without_any_traceable_code_is_a_native_extension
    assert_equal Source::NATIVE_EXTENSION, provenance([entry("Mystery", instance_methods: {x: nil})]).owner_of("Mystery")
  end

  def test_method_identical_to_plain_ruby_belongs_to_the_owner_even_with_a_location
    pristine = [entry("Kernel", instance_methods: {require: ["/ruby/lib/rubygems/core_ext/kernel_require.rb", 36], puts: nil, print: nil})]
    p = provenance([], pristine: pristine)
    assert_equal Source::CORE,
      p.method_source("Kernel", :instance_method, :require, ["/ruby/lib/rubygems/core_ext/kernel_require.rb", 36])
  end

  def test_class_plain_ruby_boots_from_a_library_is_owned_by_that_library
    pristine = [entry("Gem", instance_methods: {win_platform?: ["/ruby/lib/rubygems.rb", 5], ruby: ["/ruby/lib/rubygems.rb", 9]})]
    assert_equal Source::STDLIB, provenance([], pristine: pristine).owner_of("Gem")
  end

  def test_core_class_with_a_few_library_methods_stays_core
    pristine = [entry("Kernel", instance_methods: {
      require: ["/ruby/lib/rubygems/core_ext/kernel_require.rb", 36], puts: nil, then: ["<internal:kernel>", 1]
    })]
    assert_equal Source::CORE, provenance([], pristine: pristine).owner_of("Kernel")
  end

  def test_core_wins_a_tie_for_a_plain_ruby_class
    pristine = [entry("LoadError", instance_methods: {path: nil, message: ["/ruby/lib/bundled_gems.rb", 266]})]
    assert_equal Source::CORE, provenance([], pristine: pristine).owner_of("LoadError")
  end

  def test_library_class_extended_later_by_its_own_files_is_not_patched
    p = provenance([], pristine: [entry("Gem", instance_methods: {win_platform?: ["/ruby/lib/rubygems.rb", 5]})])
    assert_equal Source::STDLIB, p.method_source("Gem", :instance_method, :win_platform?, ["/ruby/lib/rubygems.rb", 5])
    assert_equal Source::STDLIB, p.method_source("Gem", :instance_method, :URI, ["/ruby/lib/rubygems/vendor/uri.rb", 1])
  end
end
