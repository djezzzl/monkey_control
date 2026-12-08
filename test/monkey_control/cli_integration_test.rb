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
end
