# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"

class MonkeyControl::CLIIntegrationTest < Minitest::Test
  MONKEY_CONTROL_EXE = File.expand_path("../../exe/monkey_control", __dir__)

  def setup
    @tmpdir = Dir.mktmpdir
    # Copy dummy_rails_app into tmpdir so tests don't pollute fixtures
    FileUtils.cp_r(File.join(FIXTURES_DIR, "dummy_rails_app", "."), @tmpdir)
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

  def test_check_with_no_config_fails_with_user_error
    stdout, stderr, status = run_cli("check")
    refute status.success?
    assert_equal 2, status.exitstatus
    assert_match(/no\s+\.monkey_control\.yml|monkey_control init/i, stderr + stdout)
  end

  def test_check_reports_violations_when_no_allowlist
    write_config(<<~YAML)
      preset: rails
      bootstrap: rails
      strict: true
    YAML

    stdout, _stderr, status = run_cli("check")

    File.write("stdout.yml", stdout)
    File.write("stderr.yml", _stderr)

    assert_equal 1, status.exitstatus, "expected exit 1 (violations); got: #{stdout}"
    assert_match(/Array#dummy_rails_app_sum_squares/, stdout)
  end

  def test_check_passes_when_allowlist_covers_everything
    write_config(<<~YAML)
      preset: rails
      bootstrap: rails
      strict: true
    YAML

    # Add allowlist entry for the patch the fixture introduces
    FileUtils.mkdir_p(File.join(@tmpdir, ".monkey_control", "allowed"))
    File.write(File.join(@tmpdir, ".monkey_control", "allowed", "application.yml"), <<~YAML)
      version: 1
      entries:
        - class: "Array"
          type: instance_method
          name: dummy_rails_app_sum_squares
          source_location: ":1"
    YAML

    # The patch is in the app, not a gem. The :application path is ignored.
    stdout, _stderr, status = run_cli("check")
    assert_equal 0, status.exitstatus, "expected exit 0 (no violations); got: #{stdout}"
  end

  def test_check_json_format_emits_parseable_json
    write_config(<<~YAML)
      preset: rails
      bootstrap: rails
    YAML

    stdout, _stderr, _status = run_cli("check", "--format", "json")
    require "json"
    parsed = JSON.parse(stdout)
    assert parsed.key?("count")
    assert parsed.key?("violations")
  end
end

