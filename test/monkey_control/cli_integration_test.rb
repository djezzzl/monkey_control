# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"
require "json"

class MonkeyControl::CLIIntegrationTest < Minitest::Test
  MONKEY_CONTROL_EXE = File.expand_path("../../exe/monkey_control", __dir__)

  def setup
    @tmpdir = Dir.mktmpdir
    # Copy dummy_rails_app into tmpdir so tests don't pollute fixtures
    FileUtils.cp_r(File.join(FIXTURES_DIR, "dummy_rails_app", "."), @tmpdir)
    # Each test writes the config it needs.
    FileUtils.rm_f(File.join(@tmpdir, ".monkey_control.yml"))
  end

  def teardown
    FileUtils.remove_entry(@tmpdir)
  end

  def write_config(yaml)
    File.write(File.join(@tmpdir, ".monkey_control.yml"), yaml)
  end

  def run_cli(*args, env: {})
    Open3.capture3(env, "ruby", "-I", File.expand_path("../../lib", __dir__),
      MONKEY_CONTROL_EXE, *args, chdir: @tmpdir)
  end

  def reported(*args)
    stdout, stderr, status = run_cli("check", "--format", "json", *args)
    assert_includes [0, 1], status.exitstatus, "check crashed: #{stderr}"
    refute_empty stdout, "check printed no report: #{stderr}"
    JSON.parse(stdout).fetch("violations")
  end

  def find(violations, class_name, name)
    violations.find { |v| v["class"] == class_name && v["name"] == name }
  end

  def test_check_with_no_config_fails_with_user_error
    stdout, stderr, status = run_cli("check")
    refute status.success?
    assert_equal 2, status.exitstatus
    assert_match(/no\s+\.monkey_control\.yml|monkey_control init/i, stderr + stdout)
  end

  def test_invalid_option_is_a_user_error
    _stdout, stderr, status = run_cli("check", "--format", "xml")
    assert_equal 2, status.exitstatus
    assert_match(/--format/, stderr)
  end

  def test_unknown_command_is_a_user_error
    _stdout, stderr, status = run_cli("bogus")
    assert_equal 2, status.exitstatus, stderr
  end

  def test_excluded_sources_are_not_reported
    write_config(<<~YAML)
      preset: rails
      bootstrap: rails
      watch:
        exclude_gems: [application]
    YAML

    assert_nil find(reported, "Array", "dummy_rails_app_sum_squares")
  end

  def test_check_reports_application_patch_of_core_class
    write_config(<<~YAML)
      preset: rails
      bootstrap: rails
      strict: true
    YAML

    stdout, _stderr, status = run_cli("check")

    assert_equal 1, status.exitstatus, "expected exit 1 (violations); got: #{stdout}"
    assert_match(/Array#dummy_rails_app_sum_squares/, stdout)
  end

  def test_application_patch_is_attributed_to_application_and_own_classes_are_ignored
    write_config(<<~YAML)
      preset: rails
      bootstrap: rails
    YAML

    violations = reported

    patch = find(violations, "Array", "dummy_rails_app_sum_squares")
    refute_nil patch, "expected Array#dummy_rails_app_sum_squares to be reported"
    assert_equal "application", patch["source_gem"]
    assert_empty violations.select { |v| v["class"] == "FooClass" }, "FooClass is owned by the application"
  end

  def test_allowlist_accepts_application_patch
    write_config(<<~YAML)
      preset: rails
      bootstrap: rails
    YAML
    FileUtils.mkdir_p(File.join(@tmpdir, ".monkey_control", "allowed"))
    File.write(File.join(@tmpdir, ".monkey_control", "allowed", "application.yml"), <<~YAML)
      version: 1
      entries:
        - class: "Array"
          type: instance_method
          name: dummy_rails_app_sum_squares
    YAML

    assert_nil find(reported, "Array", "dummy_rails_app_sum_squares")
  end

  def test_check_json_format_emits_parseable_json
    write_config(<<~YAML)
      preset: rails
      bootstrap: rails
    YAML

    stdout, _stderr, _status = run_cli("check", "--format", "json")
    parsed = JSON.parse(stdout)
    assert parsed.key?("count")
    assert parsed.key?("violations")
  end

  REPO_LOCKFILE = File.expand_path("../../Gemfile.lock", __dir__)

  def test_bundler_bootstrap_loads_the_gemfile_outside_bundle_exec
    Dir.mktmpdir do |app|
      FileUtils.mkdir_p(File.join(app, "patcher", "lib"))
      File.write(File.join(app, "Gemfile"), %(gem "patcher", path: "patcher"\n))
      File.write(File.join(app, "patcher", "patcher.gemspec"), <<~RUBY)
        Gem::Specification.new do |s|
          s.name = "patcher"
          s.version = "0.1.0"
          s.summary = "Patches String"
          s.authors = ["test"]
          s.files = ["lib/patcher.rb"]
        end
      RUBY
      File.write(File.join(app, "patcher", "lib", "patcher.rb"), "class String; def patcher_shout = upcase; end\n")
      File.write(File.join(app, ".monkey_control.yml"), "preset: core\nbootstrap: bundler\n")

      lockfile_before = File.read(REPO_LOCKFILE)
      stdout, stderr, status = Open3.capture3(MonkeyControl::PristineRuby::CLEAN_ENV, "ruby", "-I", File.expand_path("../../lib", __dir__),
        MONKEY_CONTROL_EXE, "check", "--format", "json", chdir: app)

      assert_includes [0, 1], status.exitstatus, "check crashed: #{stderr}"
      patch = find(JSON.parse(stdout).fetch("violations"), "String", "patcher_shout")
      refute_nil patch, "expected the Gemfile's gems to be required"
      assert_equal "patcher", patch["source_gem"]
      assert_equal lockfile_before, File.read(REPO_LOCKFILE), "the app's bundle must not touch this repo's lockfile"
    end
  end

  def test_boot_output_does_not_corrupt_the_report
    write_config("bootstrap: rails\n")
    File.write(File.join(@tmpdir, "config", "environment.rb"), "puts 'booting'\n", mode: "a")

    stdout, stderr, status = run_cli("check", "--format", "json")

    assert_includes [0, 1], status.exitstatus, "check crashed: #{stderr}"
    assert JSON.parse(stdout).key?("violations")
    assert_includes stderr, "booting"
  end

  def test_rails_application_is_eager_loaded_before_scanning
    write_config("bootstrap: rails\n")
    FileUtils.mkdir_p(File.join(@tmpdir, "app", "models"))
    File.write(File.join(@tmpdir, "app", "models", "lazy.rb"), <<~RUBY)
      class String
        def dummy_rails_app_lazy_patch
        end
      end
    RUBY
    File.write(File.join(@tmpdir, "config", "environment.rb"), <<~RUBY, mode: "a")
      module Rails
        def self.application
          @application ||= Object.new.tap do |app|
            def app.eager_load!
              require File.expand_path("../app/models/lazy", __dir__)
            end
          end
        end
      end
    RUBY

    patch = find(reported, "String", "dummy_rails_app_lazy_patch")

    refute_nil patch
    assert_equal "application", patch["source_gem"]
  end

  def test_syntax_error_while_booting_is_a_bootstrap_error
    write_config("bootstrap: rails\n")
    File.write(File.join(@tmpdir, "config", "broken.rb"), "def (\n")
    File.write(File.join(@tmpdir, "config", "environment.rb"), "require_relative 'broken'\n", mode: "a")

    _stdout, stderr, status = run_cli("check")

    assert_equal 2, status.exitstatus
    assert_includes stderr, "SyntaxError"
  end
end
