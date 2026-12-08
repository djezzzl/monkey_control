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

  def run_cli(*args, env: {}, input: "", lib: File.expand_path("../../lib", __dir__))
    Open3.capture3(env, "ruby", "-I", lib,
      MONKEY_CONTROL_EXE, *args, chdir: @tmpdir, stdin_data: input)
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

  def lib_without_shipped_presets
    lib = File.join(@tmpdir, "tool/lib")
    FileUtils.mkdir_p(File.dirname(lib))
    FileUtils.cp_r(File.expand_path("../../lib", __dir__), lib)
    FileUtils.rm_rf(File.join(lib, "monkey_control/baselines"))
    lib
  end

  def test_init_current_accepts_only_existing_patches
    stdout, stderr, status = run_cli("init", "--preset=current")
    assert status.success?, stderr + stdout
    assert_equal "rails", YAML.safe_load_file(File.join(@tmpdir, ".monkey_control.yml"))["bootstrap"]
    assert_empty reported

    File.write(File.join(@tmpdir, "config/environment.rb"), "class Array; def another_patch = 1; end\n", mode: "a")
    assert_equal ["another_patch"], reported.map { |v| v["name"] }
  end

  def test_forced_init_replaces_stale_approvals_with_only_the_selected_preset_intersection
    # Model an installed gem with a single combined baseline, without changing the checkout.
    lib = lib_without_shipped_presets
    baselines = File.join(lib, "monkey_control/baselines")
    FileUtils.mkdir_p(baselines)
    patch = {"class" => "Array", "name" => "dummy_rails_app_sum_squares", "type" => "instance_method", "source_gem" => "application"}
    entries = [patch, patch.merge("name" => "absent"), patch.merge("name" => "wrong_source", "source_gem" => "other")]
    entries << patch.merge("name" => "untraceable", "source_gem" => "unknown")
    minor = RUBY_VERSION.split(".").first(2).join(".")
    File.write(File.join(baselines, "ruby-#{minor}-rails-8.0.yml"), {"entries" => entries}.to_yaml)
    File.write(File.join(@tmpdir, "config/environment.rb"), <<~RUBY, mode: "a")
      module Rails; def self.version = "8.0.0"; end
      class Array; def wrong_source = 1; end
      Array.class_eval("def untraceable = 1", "(generated)")
    RUBY
    write_config("not valid: [")
    _, stderr, status = run_cli("init", lib: lib)
    assert_equal 2, status.exitstatus
    assert_includes stderr, "--force"
    allowed = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(allowed)
    File.write(File.join(allowed, "stale.yml"), "entries: []")

    stdout, stderr, status = run_cli("init", "--force", lib: lib)
    assert status.success?, stderr + stdout
    assert_equal "rails", YAML.safe_load_file(File.join(@tmpdir, ".monkey_control.yml"))["preset"]
    assert_equal ["application.yml"], Dir.children(allowed)
    assert_equal [patch["name"]], YAML.safe_load_file(File.join(allowed, "application.yml"))["entries"].map { |e| e["name"] }
    assert_equal "unknown", find(reported, "Array", "untraceable")["source_gem"]
  end

  def test_init_requires_force_for_orphaned_allowlists
    allowed = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(allowed)
    orphan = File.join(allowed, "stale.yml")
    File.write(orphan, "entries: []")

    _, stderr, status = run_cli("init", "--preset=current")
    assert_equal 2, status.exitstatus
    assert_match(/allowlist.*--force/i, stderr)
    assert_equal "entries: []", File.read(orphan)
    refute_path_exists File.join(@tmpdir, ".monkey_control.yml")

    _, stderr, status = run_cli("init", "--preset=current", "--force")
    assert status.success?, stderr
    refute_path_exists orphan
  end

  def test_init_cannot_reseed_while_review_is_waiting_for_a_decision
    write_config("bootstrap: rails\n")
    command = ["ruby", "-I", File.expand_path("../../lib", __dir__), MONKEY_CONTROL_EXE]
    Open3.popen2(*command, "review", "--gem=application", chdir: @tmpdir) do |input, output, review|
      prompt = +""
      until prompt.include?("help > ")
        assert IO.select([output], nil, nil, 15), "review did not prompt"
        prompt << output.readpartial(1024)
      end
      Open3.popen3(*command, "init", "--force", "--preset=current", chdir: @tmpdir) do |_, _, errors, init|
        assert init.join(10), "init waited for review instead of failing immediately"
        assert_equal 2, init.value.exitstatus
        assert_match(/retry/i, errors.read)
      ensure
        input.close
      end
      assert review.value.success?
    end
    assert_equal "bootstrap: rails\n", File.read(File.join(@tmpdir, ".monkey_control.yml"))
  end

  def test_missing_core_preset_does_not_silently_accept_current_or_write_config
    FileUtils.rm_rf(File.join(@tmpdir, "config"))
    File.write(File.join(@tmpdir, "Gemfile"), "")
    FileUtils.rm_f(File.join(@tmpdir, "Gemfile.lock"))
    _, stderr, status = run_cli("init", env: MonkeyControl::PristineRuby::CLEAN_ENV, lib: lib_without_shipped_presets)
    assert_equal 2, status.exitstatus
    assert_match(/No baseline found for preset=core/, stderr)
    refute_path_exists File.join(@tmpdir, ".monkey_control.yml")
  end

  def test_review_batch_requires_a_filter_and_can_promote_a_filtered_todo
    write_config("bootstrap: rails\n")
    File.write(File.join(@tmpdir, "config/environment.rb"), "class String; def another_patch = 1; end\n", mode: "a")
    _, stderr, status = run_cli("review", "--batch=allow")
    assert_equal 2, status.exitstatus
    assert_match(/--gem.*--class/, stderr)

    _, stderr, status = run_cli("review", "--gem=application", "--batch=todo")
    assert status.success?, stderr
    violations = reported
    assert_equal "warning", find(violations, "Array", "dummy_rails_app_sum_squares")["severity"]
    assert_equal "warning", find(violations, "String", "another_patch")["severity"]
    assert violations.reject { |v| v["source_gem"] == "application" }.none? { |v| v["severity"] == "warning" }

    _, stderr, status = run_cli("review", "--class=Array", "--batch=allow")
    assert status.success?, stderr
    assert_nil find(reported, "Array", "dummy_rails_app_sum_squares")
    todos = YAML.safe_load_file(File.join(@tmpdir, ".monkey_control/todo.yml"))["entries"]
    assert_equal ["another_patch"], todos.map { |e| e["name"] }
  end

  def test_review_help_skip_and_quit_or_eof_preserve_decisions
    write_config("bootstrap: rails\n")
    File.write(File.join(@tmpdir, "config/environment.rb"), <<~RUBY, mode: "a")
      class Array
        def aaa_first = 1
        def bbb_second = 2
        def ccc_third = 3
      end
    RUBY
    args = %w[review --gem=application --class=Array]
    stdout, stderr, status = run_cli(*args, input: "?\ns\nallow\nq\n")
    assert status.success?, stderr
    assert_match(/todo records a warning/, stdout)
    pending = reported.select { |v| v["source_gem"] == "application" }
    assert_equal %w[aaa_first ccc_third dummy_rails_app_sum_squares], pending.map { |v| v["name"] }.sort
    assert pending.all? { |v| v["severity"] == "violation" }

    _, stderr, status = run_cli(*args, input: "t\n")
    assert status.success?, stderr
    pending = reported.select { |v| v["source_gem"] == "application" }
    assert_equal %w[violation violation warning], pending.map { |v| v["severity"] }.sort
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
