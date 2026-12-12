# frozen_string_literal: true

require "test_helper"
require "monkey_control/bootstrap"
require "monkey_control/config"
require "fileutils"
require "tmpdir"

class MonkeyControl::BootstrapTest < Minitest::Test
  def fork_in_dir(dir)
    pid = fork do
      Dir.chdir(dir)
      begin
        yield
        exit 0
      rescue => e
        warn "BootstrapTest child failed: #{e.class}: #{e.message}"
        exit 1
      end
    end
    Process.wait(pid)
    $?.exitstatus
  end

  def test_bundler_bootstrap_loads_app_in_fixture
    skip "fork not supported on this platform" unless Process.respond_to?(:fork)

    status = fork_in_dir(File.join(FIXTURES_DIR, "dummy_plain_gem")) do
      $LOAD_PATH.unshift(File.expand_path("lib", Dir.pwd))
      config = MonkeyControl::Config.new("preset" => "ruby", "bootstrap" => "bundler",
        "require_paths" => ["dummy_plain_gem"])
      MonkeyControl::Bootstrap.create_for(config, app_root: Dir.pwd).load!

      raise "patch not applied" unless "x".respond_to?(:dummy_plain_gem_helper)
    end

    assert_equal 0, status
  end

  def test_bundler_bootstrap_wraps_syntax_errors_in_required_paths
    skip "fork not supported on this platform" unless Process.respond_to?(:fork)

    broken = File.join(Dir.mktmpdir, "broken.rb")
    File.write(broken, "def (\n")
    status = fork_in_dir(File.join(FIXTURES_DIR, "dummy_plain_gem")) do
      config = MonkeyControl::Config.new("preset" => "ruby", "bootstrap" => "bundler", "require_paths" => [broken])
      MonkeyControl::Bootstrap.create_for(config, app_root: Dir.pwd).load!
    rescue MonkeyControl::BootstrapError
      exit 0
    end

    assert_equal 0, status
  end

  def test_rails_bootstrap_requires_environment_rb
    skip "fork not supported on this platform" unless Process.respond_to?(:fork)

    status = fork_in_dir(File.join(FIXTURES_DIR, "dummy_rails_app")) do
      config = MonkeyControl::Config.new("preset" => "rails", "bootstrap" => "rails")
      MonkeyControl::Bootstrap.create_for(config, app_root: Dir.pwd).load!

      raise "patch not applied" unless [].respond_to?(:dummy_rails_app_sum_squares)
    end

    assert_equal 0, status
  end

  def test_rails_bootstrap_raises_when_environment_missing
    skip "fork not supported on this platform" unless Process.respond_to?(:fork)

    status = fork_in_dir(Dir.tmpdir) do
      config = MonkeyControl::Config.new("preset" => "rails", "bootstrap" => "rails")
      begin
        MonkeyControl::Bootstrap.create_for(config, app_root: Dir.pwd).load!
      rescue MonkeyControl::BootstrapError
        exit 0
      end
      exit 1
    end

    assert_equal 0, status
  end

  def test_rails_wired_mixins_are_helpers_from_helpers_path_in_helper_containers
    skip "fork not supported on this platform" unless Process.respond_to?(:fork)

    dir = Dir.mktmpdir
    FileUtils.mkdir_p([File.join(dir, "app/helpers"), File.join(dir, "lib")])
    File.write(File.join(dir, "app/helpers/application_helper.rb"), "module ApplicationHelper; end\n")
    File.write(File.join(dir, "lib/other_helper.rb"), "module OtherHelper; end\n")
    status = fork_in_dir(dir) do
      require File.join(dir, "app/helpers/application_helper")
      require File.join(dir, "lib/other_helper")
      helpers = File.join(dir, "app/helpers")
      Object.const_set(:AbstractController, Module.new)
      AbstractController.const_set(:Helpers, Module.new)
      controller = Class.new { include AbstractController::Helpers }
      Object.const_set(:FakeController, controller)
      # Application classes may define `<` for their own comparisons.
      Object.const_set(:Version, Class.new { def self.<(other) = raise(ArgumentError, "not a version") })
      controller.const_set(:HelperMethods, Module.new { include ApplicationHelper, OtherHelper })
      controller.define_singleton_method(:_helpers) { controller::HelperMethods }
      controller.define_singleton_method(:helpers_path) { [helpers] }
      config = MonkeyControl::Config.new("preset" => "rails", "bootstrap" => "rails")

      wired = MonkeyControl::Bootstrap.create_for(config, app_root: dir).wired_mixins
      raise "unexpected #{wired.inspect}" unless wired == [["FakeController::HelperMethods", "ApplicationHelper"]]
    end

    assert_equal 0, status
  end

  def test_rails_bootstrap_forces_eager_loading_right_after_environment_config
    skip "fork not supported on this platform" unless Process.respond_to?(:fork)

    [false, true].each do |initialized|
      dir = Dir.mktmpdir
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config/application.rb"), <<~RUBY)
        (Object.const_defined?(:APPLICATION_LOADS) ? APPLICATION_LOADS : Object.const_set(:APPLICATION_LOADS, [])) << :load
        module Rails
          class Application
            Config = Struct.new(:eager_load)
            def self.initializers = (@initializers ||= [])
            def self.initializer(name, options, &block) = initializers << [name, options, block]
            def config = (@config ||= Config.new(false))
            def initialized? = #{initialized}
            def eager_load! = nil
          end
          def self.application = (@application ||= Application.new)
        end
      RUBY
      File.write(File.join(dir, "config/environment.rb"), <<~RUBY)
        require_relative "application"
        Rails::Application.initializers.each { |_, _, block| block.call(Rails.application) }
      RUBY
      status = fork_in_dir(dir) do
        config = MonkeyControl::Config.new("preset" => "rails", "bootstrap" => "rails")
        MonkeyControl::Bootstrap.create_for(config, app_root: dir).load!

        registered = Rails::Application.initializers.map { |name, options, _| [name, options] }
        expected = initialized ? [] : [[:monkey_control_eager_load, {after: :load_environment_config, before: :load_environment_hook}]]
        raise "registered #{registered.inspect}" unless registered == expected
        raise "eager_load is #{Rails.application.config.eager_load}" unless Rails.application.config.eager_load == !initialized
        loads = Object.const_get(:APPLICATION_LOADS).size
        raise "application.rb loaded #{loads} times" unless loads == 1
      end

      assert_equal 0, status, "initialized: #{initialized}"
    end
  end

  def test_factory_picks_strategy_from_config
    rails_cfg = MonkeyControl::Config.new("preset" => "ruby", "bootstrap" => "rails")
    bundler_cfg = MonkeyControl::Config.new("preset" => "ruby", "bootstrap" => "bundler")

    assert_kind_of MonkeyControl::Bootstrap::Rails,
      MonkeyControl::Bootstrap.create_for(rails_cfg, app_root: "/tmp")
    assert_kind_of MonkeyControl::Bootstrap::Bundler,
      MonkeyControl::Bootstrap.create_for(bundler_cfg, app_root: "/tmp")
  end
end
