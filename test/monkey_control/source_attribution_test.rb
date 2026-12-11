# frozen_string_literal: true

require "test_helper"

class MonkeyControl::SourceAttributionTest < Minitest::Test
  FakeSpec = Struct.new(:name, :full_gem_path, :extension_dir)
  Source = MonkeyControl::Source

  def setup
    @attr = MonkeyControl::SourceAttribution.new(
      specs: [
        FakeSpec.new("activesupport", "/gems/activesupport-7.1.2"),
        FakeSpec.new("devise", "/app/vendor/bundle/gems/devise-4.9.0",
          "/app/vendor/bundle/extensions/x86_64-linux/4.0.0/devise-4.9.0")
      ],
      app_root: "/app",
      stdlib_dirs: ["/ruby/lib/ruby/3.4.0"]
    )
  end

  def test_path_inside_gem
    assert_equal Source.gem("activesupport"), @attr.source_for("/gems/activesupport-7.1.2/lib/foo.rb")
  end

  def test_path_inside_app_root
    assert_equal Source::APPLICATION, @attr.source_for("/app/lib/my_code.rb")
  end

  def test_gem_vendored_inside_app_belongs_to_gem
    assert_equal Source.gem("devise"), @attr.source_for("/app/vendor/bundle/gems/devise-4.9.0/lib/devise.rb")
  end

  def test_app_nested_in_a_gem_checkout_is_not_owned_by_the_enclosing_gem
    root = MonkeyControl::SourceAttribution::OWN_ROOT
    attribution = MonkeyControl::SourceAttribution.new(
      specs: [FakeSpec.new("monkey_control", root)],
      app_root: "#{root}/test/app"
    )
    assert_equal Source::APPLICATION, attribution.source_for("#{root}/test/app/config/application.rb")
    assert_equal Source.gem("monkey_control"), attribution.source_for("#{root}/lib/monkey_control.rb")
  end

  def test_app_inside_versioned_gems_checkout_is_application_with_or_without_a_spec
    root = "/work/gems/widget-1.0.0"
    [[], [FakeSpec.new("widget", root)]].each do |specs|
      attribution = MonkeyControl::SourceAttribution.new(specs: specs, app_root: "#{root}/test/dummy")

      assert_equal Source::APPLICATION, attribution.source_for("#{root}/test/dummy/config/application.rb")
      assert_equal Source.gem("widget"), attribution.source_for("#{root}/lib/widget.rb")
    end
  end

  def test_actual_gems_nested_inside_versioned_checkout_app_still_belong_to_gems
    app = "/work/gems/widget-1.0.0/test/dummy"
    gem_root = "#{app}/vendor/bundle/gems/foo-2.0.0"
    attribution = MonkeyControl::SourceAttribution.new(
      specs: [FakeSpec.new("registered-foo", gem_root)], app_root: app
    )
    assert_equal Source.gem("registered-foo"), attribution.source_for("#{gem_root}/lib/foo.rb")

    attribution = MonkeyControl::SourceAttribution.new(specs: [], app_root: app)
    assert_equal Source.gem("foo"), attribution.source_for("#{gem_root}/lib/foo.rb")
  end

  def test_vendored_gem_extension_dir_belongs_to_gem
    path = "/app/vendor/bundle/extensions/x86_64-linux/4.0.0/devise-4.9.0/devise/ext.rb"
    assert_equal Source.gem("devise"), @attr.source_for(path)
  end

  def test_path_inside_stdlib
    assert_equal Source::STDLIB, @attr.source_for("/ruby/lib/ruby/3.4.0/set.rb")
  end

  def test_internal_path_is_core
    assert_equal Source::CORE, @attr.source_for("<internal:array>")
  end

  def test_installed_gem_outside_bundle_is_named_by_directory
    assert_equal Source.gem("oj"), @attr.source_for("/home/me/.gem/ruby/3.4.0/gems/oj-3.16.1/lib/oj.rb")
  end

  def test_reuses_attribution_for_equal_paths
    path = "/home/me/.gem/ruby/3.4.0/gems/oj-3.16.1/lib/oj.rb"
    source = @attr.source_for(path)

    assert_equal Source.gem("oj"), source
    assert_same source, @attr.source_for(path.dup)
    assert_same source, @attr.source_for("(eval at #{path}:208)")
  end

  def test_cached_paths_preserve_attribution_when_the_caller_mutates_a_path
    path = +"/app/lib/my_code.rb"
    assert_equal Source::APPLICATION, @attr.source_for(path)

    path.replace("/somewhere/else/file.rb")
    assert_equal Source::UNKNOWN, @attr.source_for(path)
    assert_equal Source::APPLICATION, @attr.source_for("/app/lib/my_code.rb")
  end

  def test_cache_is_scoped_to_the_attributions_roots
    path = "/app/lib/my_code.rb"
    assert_equal Source::APPLICATION, @attr.source_for(path)

    other = MonkeyControl::SourceAttribution.new(
      specs: [FakeSpec.new("my_gem", "/app")], app_root: "/other_app", stdlib_dirs: []
    )
    assert_equal Source.gem("my_gem"), other.source_for(path)
    assert_equal Source::APPLICATION, @attr.source_for(path)
  end

  def test_eval_is_attributed_to_the_file_calling_it
    assert_equal Source.gem("activesupport"), @attr.source_for("(eval at /gems/activesupport-7.1.2/lib/foo.rb:208)")
  end

  def test_untraceable_paths_are_unknown
    assert_equal Source::UNKNOWN, @attr.source_for("(eval)")
    assert_equal Source::UNKNOWN, @attr.source_for("(irb)")
    assert_equal Source::UNKNOWN, @attr.source_for("/somewhere/else/file.rb")
  end

  def test_sibling_directory_with_common_prefix_is_not_inside
    assert_equal Source::UNKNOWN, @attr.source_for("/application/x.rb")
  end

  def test_factory_from_bundler
    skip "requires Bundler" unless defined?(::Bundler)
    assert_kind_of MonkeyControl::SourceAttribution, MonkeyControl::SourceAttribution.from_bundler(app_root: Dir.pwd)
  end
end
