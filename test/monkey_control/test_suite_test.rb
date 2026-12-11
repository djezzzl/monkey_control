# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"

class MonkeyControl::TestSuiteTest < Minitest::Test
  LIB = File.expand_path("../../lib", __dir__)
  PATCH = "monkey_control_late_patch"

  def setup
    @root = Dir.mktmpdir("post-suite-", __dir__)
    @excluded = Gem.loaded_specs.keys + %w[ruby-core ruby-stdlib native-extension unknown]
    write_config
    File.write(File.join(@root, "late.rb"), <<~RUBY)
      class Array
        def #{PATCH}
          :patched
        end
      end
    RUBY
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def write_config(strict: true, strict_todo: false, excluded: @excluded)
    File.write(File.join(@root, ".monkey_control.yml"),
      {"strict" => strict, "strict_todo" => strict_todo, "require_paths" => ["must_not_boot"],
       "watch" => {"exclude_gems" => excluded}}.to_yaml)
  end

  def run_script(script, env: {})
    File.write(File.join(@root, "suite.rb"), script)
    Open3.capture3({"MT_NO_PLUGINS" => "1"}.merge(env), RbConfig.ruby, "-I", LIB,
      File.join(@root, "suite.rb"), chdir: @root)
  end

  def suite(before: 'require "monkey_control/minitest"', body: 'require_relative "late"; assert_equal :patched, [].monkey_control_late_patch', after: "")
    <<~RUBY
      #{before}
      require "minitest/autorun"
      class LatePatchTest < Minitest::Test
        def test_late_patch
          #{body}
        end
      end
      #{after}
    RUBY
  end

  def assert_run(expected, script)
    stdout, stderr, status = run_script(script)
    assert_equal expected, status.exitstatus, "#{stdout}\n#{stderr}"
    [stdout, stderr]
  end

  def test_adapter_scans_late_requires_once_after_autorun_with_duplicate_install
    stdout, = assert_run(1, suite(after: "MonkeyControl::Minitest.install!\nMonkeyControl::Minitest.install!"))
    assert_equal 1, stdout.scan("Array##{PATCH}").length
    assert_operator stdout.index("1 runs, 1 assertions"), :<, stdout.index("Array##{PATCH}")
    refute File.exist?(File.join(@root, ".monkey_control"))
  end

  def test_adapter_loaded_after_autorun_detects_first_call_patch
    stdout, = assert_run(1, suite(
      before: 'require "minitest/autorun"; require "monkey_control/minitest"',
      body: "Class.new { def self.activate; Array.class_eval { def #{PATCH}; :patched; end }; end }.activate\nassert true"
    ))
    assert_includes stdout, "Array##{PATCH}"
  end

  def test_plain_require_and_environment_do_not_activate_scanning
    stdout, = assert_run(0, suite(before: 'ENV["MONKEY_CONTROL_TRACE"] = "1"; require "monkey_control"'))
    refute_includes stdout, "Array##{PATCH}"
  end

  def test_non_strict_reports_without_failing
    write_config(strict: false)
    stdout, = assert_run(0, suite)
    assert_includes stdout, "Array##{PATCH}"
  end

  def test_approval_is_read_without_rewriting_it
    dir = File.join(@root, ".monkey_control", "allowed")
    FileUtils.mkdir_p(dir)
    path = File.join(dir, "application.yml")
    approval = "version: 1\nentries:\n  - {class: Array, type: instance_method, name: #{PATCH}}\n"
    File.write(path, approval)
    stdout, = assert_run(0, suite)
    refute_includes stdout, "Array##{PATCH}"
    assert_equal approval, File.read(path)
  end

  def test_todo_warning_only_fails_with_strict_todo
    FileUtils.mkdir_p(File.join(@root, ".monkey_control"))
    path = File.join(@root, ".monkey_control", "todo.yml")
    todo = "version: 1\nentries:\n  - {class: Array, type: instance_method, name: #{PATCH}, source_gem: application}\n"
    File.write(path, todo)
    stdout, = assert_run(0, suite)
    assert_includes stdout, "warning(s)"
    write_config(strict_todo: true)
    assert_run(1, suite)
    write_config(strict: false, strict_todo: true)
    assert_run(0, suite)
    assert_equal todo, File.read(path)
  end

  def test_source_exclusions
    write_config(excluded: @excluded + ["application"])
    stdout, = assert_run(0, suite)
    refute_includes stdout, "Array##{PATCH}"
  end

  def test_missing_and_malformed_configuration_fail_after_tests
    [nil, "strict: ["].each do |config|
      path = File.join(@root, ".monkey_control.yml")
      config ? File.write(path, config) : File.delete(path)
      stdout, stderr = assert_run(2, suite)
      assert_includes stdout, "1 runs, 1 assertions"
      assert_includes stderr, "Error:"
    end
  end

  def test_failed_tests_keep_failure_status_even_with_configuration_error
    File.delete(File.join(@root, ".monkey_control.yml"))
    stdout, stderr = assert_run(1, suite(body: 'flunk "existing failure"'))
    assert_includes stdout, "existing failure"
    assert_includes stderr, "Error:"
  end

  def test_failed_tests_still_report_late_patches
    stdout, = assert_run(1, suite(body: 'require_relative "late"; flunk "existing failure"'))
    assert_includes stdout, "Array##{PATCH}"
    assert_includes stdout, "existing failure"
  end

  def test_malformed_approval_and_todo_are_configuration_errors
    FileUtils.mkdir_p(File.join(@root, ".monkey_control", "allowed"))
    ["allowed/application.yml", "todo.yml"].each do |name|
      path = File.join(@root, ".monkey_control", name)
      File.write(path, "version: 99\nentries: []\n")
      _stdout, stderr = assert_run(2, suite)
      assert_includes stderr, "Error:"
      File.delete(path)
    end
  end

  def test_existing_nonzero_exit_status_from_after_run_is_preserved
    stdout, stderr = assert_run(7, suite(
      before: 'require "minitest/autorun"; Minitest.after_run { exit 7 }; require "monkey_control/minitest"'
    ))
    assert_includes stdout, "Array##{PATCH}"
    refute_includes stderr, "Error:"
  end

  def test_explicit_check_uses_captured_root_and_scans_once_without_booting
    stdout, = assert_run(1, <<~RUBY)
      require "monkey_control/test_suite"
      require_relative "late"
      Dir.chdir(#{File.dirname(@root).dump})
      first = MonkeyControl::TestSuite.check
      abort "different result" unless first == MonkeyControl::TestSuite.check
      exit first
    RUBY
    assert_equal 1, stdout.scan("Array##{PATCH}").length
  end

  def test_explicit_check_discovers_bundle_at_captured_root_without_bundle_exec_environment
    File.write(File.join(@root, "Gemfile"), 'source "https://rubygems.org"')
    stdout, stderr, status = run_script(<<~RUBY, env: MonkeyControl::PristineRuby::CLEAN_ENV)
      require "monkey_control/test_suite"
      require_relative "late"
      Dir.chdir("/")
      status = MonkeyControl::TestSuite.check(format: :json)
      abort "changed caller cwd" unless Dir.pwd == "/"
      exit status
    RUBY
    assert_equal 1, status.exitstatus, "#{stdout}\n#{stderr}"
    patch = JSON.parse(stdout).fetch("violations").find { |v| v["name"] == PATCH }
    assert_equal "application", patch.fetch("source_gem")
  end

  def test_explicit_check_json_without_framework_dependency_or_stdout_reopen
    stdout, = assert_run(1, <<~RUBY)
      require "monkey_control/test_suite"
      abort "loaded minitest" if defined?(::Minitest)
      require_relative "late"
      def $stdout.monkey_control_stdout_marker
        true
      end
      status = MonkeyControl::TestSuite.check(format: :json)
      abort "stdout was reopened" unless $stdout.monkey_control_stdout_marker
      exit status
    RUBY
    patch = JSON.parse(stdout).fetch("violations").find { |v| v["name"] == PATCH }
    assert_equal "application", patch.fetch("source_gem")
    assert_equal "instance_method", patch.fetch("type")
    assert_equal "violation", patch.fetch("severity")
  end

  def write_noisy_gemfile
    File.write(File.join(@root, "Gemfile"), <<~RUBY)
      source "https://rubygems.org"
      puts "Gemfile global stdout"
      STDOUT.puts "Gemfile direct stdout"
    RUBY
  end

  def test_gemfile_output_goes_to_stderr_without_corrupting_json_or_stdout_singleton
    write_noisy_gemfile
    stdout, stderr, status = run_script(<<~RUBY, env: MonkeyControl::PristineRuby::CLEAN_ENV)
      require "monkey_control/test_suite"
      require_relative "late"
      def STDOUT.monkey_control_stdout_marker
        true
      end
      status = MonkeyControl::TestSuite.check(format: :json)
      abort "stdout singleton lost" unless STDOUT.monkey_control_stdout_marker
      exit status
    RUBY
    assert_equal 1, status.exitstatus, "#{stdout}\n#{stderr}"
    assert_match(/\A\{/, stdout)
    violations = JSON.parse(stdout).fetch("violations")
    assert violations.any? { |v| v["class"] == "STDOUT" && v["name"] == "monkey_control_stdout_marker" }
    assert_includes stderr, "Gemfile global stdout"
    assert_includes stderr, "Gemfile direct stdout"
  end

  def test_gemfile_output_respects_custom_report_and_diagnostic_streams
    write_noisy_gemfile
    stdout, stderr, status = run_script(<<~RUBY, env: MonkeyControl::PristineRuby::CLEAN_ENV)
      require "monkey_control/test_suite"
      require "stringio"
      require_relative "late"
      def STDOUT.monkey_control_stdout_marker
        true
      end
      report = StringIO.new
      errors = StringIO.new
      original = $stdout
      status = MonkeyControl::TestSuite.check(stdout: report, stderr: errors, format: :json)
      abort "stdout reassigned" unless $stdout.equal?(original)
      abort "stdout singleton lost" unless STDOUT.monkey_control_stdout_marker
      STDOUT.puts JSON.generate(report: JSON.parse(report.string), diagnostics: errors.string)
      exit status
    RUBY
    assert_equal 1, status.exitstatus, "#{stdout}\n#{stderr}"
    assert_match(/\A\{/, stdout)
    result = JSON.parse(stdout)
    assert result.fetch("report").fetch("violations").any? { |v| v["name"] == PATCH }
    assert_includes result.fetch("diagnostics"), "Gemfile global stdout"
    assert_includes result.fetch("diagnostics"), "Gemfile direct stdout"
    assert_empty stderr
  end

  def test_failing_gemfile_restores_stdout_and_drains_diagnostics_before_reporting_error
    write_noisy_gemfile
    File.write(File.join(@root, "Gemfile"), <<~RUBY, mode: "a")
      STDOUT.write "x" * 100_000
      raise "Gemfile failed"
    RUBY
    stdout, stderr, status = run_script(<<~RUBY, env: MonkeyControl::PristineRuby::CLEAN_ENV)
      require "monkey_control/test_suite"
      require "stringio"
      def STDOUT.monkey_control_stdout_marker
        true
      end
      report = StringIO.new
      errors = StringIO.new
      original = $stdout
      status = MonkeyControl::TestSuite.check(stdout: report, stderr: errors, format: :json)
      abort "stdout reassigned" unless $stdout.equal?(original)
      abort "stdout singleton lost" unless STDOUT.monkey_control_stdout_marker
      STDOUT.puts JSON.generate(report: report.string, diagnostics: errors.string)
      exit status
    RUBY
    assert_equal 2, status.exitstatus, stderr
    result = JSON.parse(stdout)
    assert_empty result.fetch("report")
    diagnostics = result.fetch("diagnostics")
    assert_includes diagnostics, "Gemfile global stdout"
    assert_includes diagnostics, "Gemfile direct stdout"
    assert_includes diagnostics, "x" * 100_000
    assert_operator diagnostics.index("Gemfile direct stdout"), :<, diagnostics.index("Error:")
    assert_empty stderr
  end

  def test_after_run_patches_are_included_and_root_is_captured
    stdout, = assert_run(1, suite(body: "assert true", after: <<~RUBY))
      Minitest.after_run do
        require_relative "late"
        Dir.chdir(#{File.dirname(@root).dump})
      end
    RUBY
    assert_includes stdout, "Array##{PATCH}"
  end

  def test_inherited_adapter_does_not_scan_in_fork
    stdout, = assert_run(1, suite(body: <<~RUBY))
      pid = fork { exit 0 }
      Process.wait(pid)
      assert_equal 0, $?.exitstatus
      require_relative "late"
    RUBY
    assert_equal 1, stdout.scan("Array##{PATCH}").length
  end

  def test_inherited_finalizer_does_not_scan_when_after_run_forks
    stdout, = assert_run(1, suite(before: <<~RUBY))
      require "minitest/autorun"
      Minitest.after_run do
        pid = fork { exit 0 }
        Process.wait(pid)
        raise "child scanned" unless $?.success?
      end
      require "monkey_control/minitest"
    RUBY
    assert_equal 1, stdout.scan("Array##{PATCH}").length
  end

  def test_scan_errors_return_two
    _stdout, stderr = assert_run(2, <<~RUBY)
      require "monkey_control/test_suite"
      class MonkeyControl::Scanner
        def call
          raise "scan failed"
        end
      end
      exit MonkeyControl::TestSuite.check
    RUBY
    assert_includes stderr, "scan failed"
  end
end
