# frozen_string_literal: true

require "test_helper"
require "monkey_control/bootstrap"
require "monkey_control/config"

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
      config = MonkeyControl::Config.new("preset" => "core", "bootstrap" => "bundler",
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
      config = MonkeyControl::Config.new("preset" => "core", "bootstrap" => "bundler", "require_paths" => [broken])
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

  def test_factory_picks_strategy_from_config
    rails_cfg = MonkeyControl::Config.new("preset" => "core", "bootstrap" => "rails")
    bundler_cfg = MonkeyControl::Config.new("preset" => "core", "bootstrap" => "bundler")

    assert_kind_of MonkeyControl::Bootstrap::Rails,
      MonkeyControl::Bootstrap.create_for(rails_cfg, app_root: "/tmp")
    assert_kind_of MonkeyControl::Bootstrap::Bundler,
      MonkeyControl::Bootstrap.create_for(bundler_cfg, app_root: "/tmp")
  end
end

