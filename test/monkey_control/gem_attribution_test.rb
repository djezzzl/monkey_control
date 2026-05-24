# frozen_string_literal: true

require "test_helper"
require "monkey_control/gem_attribution"

class MonkeyControl::GemAttributionTest < Minitest::Test
  FakeSpec = Struct.new(:name, :full_gem_path)

  def setup
    @specs = [
      FakeSpec.new("activesupport", "/gems/activesupport-7.1.2"),
      FakeSpec.new("devise", "/gems/devise-4.9.0"),
      FakeSpec.new("activerecord", "/gems/activerecord-7.1.2")
    ]
    @app_root = "/app"
    @attr = MonkeyControl::GemAttribution.new(specs: @specs, app_root: @app_root)
  end

  def test_resolves_path_inside_gem
    assert_equal "activesupport", @attr.gem_for("/gems/activesupport-7.1.2/lib/foo.rb")
    assert_equal "devise", @attr.gem_for("/gems/devise-4.9.0/lib/devise/models.rb")
  end

  def test_resolves_path_inside_app_root_to_application
    assert_equal :application, @attr.gem_for("/app/lib/my_code.rb")
  end

  def test_resolves_unknown_path
    assert_equal :unknown, @attr.gem_for("/somewhere/else/file.rb")
  end

  def test_nil_path_is_unknown
    assert_equal :unknown, @attr.gem_for(nil)
  end

  def test_handles_eval_paths
    assert_equal :unknown, @attr.gem_for("(eval)")
    assert_equal :unknown, @attr.gem_for("(irb)")
  end

  def test_longest_prefix_wins_for_nested_gem_paths
    nested = [
      FakeSpec.new("outer", "/gems/outer"),
      FakeSpec.new("inner", "/gems/outer/vendor/inner")
    ]
    attr = MonkeyControl::GemAttribution.new(specs: nested, app_root: "/app")
    assert_equal "inner", attr.gem_for("/gems/outer/vendor/inner/lib/x.rb")
    assert_equal "outer", attr.gem_for("/gems/outer/lib/y.rb")
  end

  def test_factory_from_bundler
    skip "requires Bundler" unless defined?(::Bundler)
    attr = MonkeyControl::GemAttribution.from_bundler(app_root: Dir.pwd)
    assert_kind_of MonkeyControl::GemAttribution, attr
  end
end

