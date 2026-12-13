# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"
require "json"
require "monkey_control/cli"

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

  def run_cli(*args, env: {}, input: "")
    Open3.capture3(env, "ruby", "-I", File.expand_path("../../lib", __dir__),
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

  def test_check_with_no_config_fails_with_user_error
    stdout, stderr, status = run_cli("check")
    refute status.success?
    assert_equal 2, status.exitstatus
    assert_match(/no\s+\.monkey_control\.yml|monkey_control init/i, stderr + stdout)
  end

  def test_malformed_config_is_a_user_error
    ["[]\n", "watch: true\n", "--- !ruby/object:Object {}\n"].each do |yaml|
      write_config(yaml)
      _stdout, stderr, status = run_cli("check")
      assert_equal 2, status.exitstatus, "#{yaml.inspect}: #{stderr}"
      refute_match(/Unexpected error/, stderr)
    end
  end

  def test_unreadable_approval_directory_is_a_user_error
    write_config("bootstrap: rails\n")
    dir = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "application.yml"), "entries: []\n")

    [0, 0o644].each do |mode|
      File.chmod(mode, dir)
      skip "This user can read/search permission-denied directories" if File.readable?(dir) && File.executable?(dir)

      [%w[check], %w[review], %w[init --force --preset current]].each do |args|
        _stdout, stderr, status = run_cli(*args)
        assert_equal 2, status.exitstatus, "#{mode.to_s(8)}: #{args.join(" ")}: #{stderr}"
        assert_includes stderr, dir.delete_prefix("#{@tmpdir}/")
        assert_match(/permissions/i, stderr)
      end
    end
  ensure
    File.chmod(0o700, dir) if dir && File.directory?(dir)
  end

  def test_directory_inputs_are_user_errors_without_writes
    paths = %w[.monkey_control.yml .monkey_control/todo.yml .monkey_control/allowed/application.yml]
    paths.each do |relative|
      write_config("bootstrap: rails\n")
      path = File.join(@tmpdir, relative)
      File.unlink(path) if File.file?(path)
      FileUtils.mkdir_p(path)
      before = project_state

      [%w[check], %w[review], %w[init --force --preset current]].each do |args|
        stdout, stderr, status = run_cli(*args)
        assert_equal 2, status.exitstatus, "#{relative}: #{args.join(" ")}: #{stdout}#{stderr}"
        assert_includes stderr, File.basename(relative)
        refute_includes stderr, "Unexpected error"
        assert_match(/regular file|Move.*aside/i, stderr)
        assert_equal before, project_state
      end
      Dir.rmdir(path)
    end
  end

  def test_unreadable_inputs_are_user_errors_without_writes
    paths = %w[.monkey_control.yml .monkey_control/todo.yml .monkey_control/allowed/application.yml]
    paths.each do |relative|
      write_config("bootstrap: rails\n")
      path = File.join(@tmpdir, relative)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "entries: []\n") unless relative == ".monkey_control.yml"
      before = project_state
      File.chmod(0, path)
      skip "This user can read permission-denied files" if File.readable?(path)

      [%w[check], %w[review], %w[init --force --preset current]].each do |args|
        stdout, stderr, status = run_cli(*args)
        assert_equal 2, status.exitstatus, "#{relative}: #{args.join(" ")}: #{stdout}#{stderr}"
        assert_includes stderr, relative
        assert_match(/permissions/i, stderr)
        refute_includes stderr, "Unexpected error"
      end
      File.chmod(0o600, path)
      assert_equal before, project_state
    ensure
      File.chmod(0o600, path) if path && File.file?(path)
    end
  end

  def test_verbose_help_and_version_options_are_accepted
    _stdout, stderr, status = run_cli("check", "--verbose")
    assert_equal 2, status.exitstatus
    assert_match(/run `monkey_control init --preset/, stderr)

    [%w[--verbose check], %w[--verbose true check]].each do |args|
      _stdout, stderr, status = run_cli(*args)
      assert_equal 2, status.exitstatus, args.join(" ")
      assert_match(/run `monkey_control init --preset/, stderr)
    end

    stdout, _stderr, status = run_cli("check", "--help")
    assert_equal 0, status.exitstatus
    assert_match(/monkey_control check/, stdout)

    stdout, _stderr, status = run_cli("--version")
    assert_equal 0, status.exitstatus
    assert_equal MonkeyControl::VERSION, stdout.strip

    [%w[--verbose --version], %w[--verbose=true --version], %w[--verbose true -v], %w[--verbose f --version], %w[--verbose=FALSE -v]].each do |args|
      stdout, _stderr, status = run_cli(*args)
      assert_equal 0, status.exitstatus, args.join(" ")
      assert_equal MonkeyControl::VERSION, stdout.strip
    end

    _stdout, _stderr, status = run_cli("--verbose-extra", "--version")
    refute_equal 0, status.exitstatus
  end

  def test_verbose_uses_the_effective_value
    assert MonkeyControl::CLI.verbose?(%w[check --verbose])
    assert MonkeyControl::CLI.verbose?(%w[--verbose=true check])
    refute MonkeyControl::CLI.verbose?(%w[check --verbose false])
    refute MonkeyControl::CLI.verbose?(%w[check --verbose --no-verbose])
    refute MonkeyControl::CLI.verbose?(%w[check --verbose f])
    refute MonkeyControl::CLI.verbose?(%w[--verbose=FALSE check])
  end

  def test_leading_options_keep_their_order_after_the_command
    assert_equal %w[check --strict false --strict true],
      MonkeyControl::CLI.normalize_argv(%w[--strict false check --strict true])
    assert_equal %w[review --gem version], MonkeyControl::CLI.normalize_argv(%w[--gem version review])
    assert_raises(Thor::Error) { MonkeyControl::CLI.normalize_argv(%w[--verbose che]) }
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

  def seed_stale_decisions
    _stdout, stderr, status = run_cli("init", "--preset", "current", "--bootstrap", "rails")
    assert_equal 0, status.exitstatus, stderr
    write_config("bootstrap: rails\n")
    dir = File.join(@tmpdir, ".monkey_control", "allowed")
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "application.yml"), <<~YAML)
      version: 1
      entries:
        - {class: Array, type: instance_method, name: dummy_rails_app_sum_squares}
        - {class: Array, type: instance_method, name: disappeared_patch}
    YAML
    File.write(File.join(@tmpdir, ".monkey_control", "todo.yml"), <<~YAML)
      version: 1
      entries:
        - {class: String, type: singleton_method, name: old_patch, source_gem: application}
        - {class: String, type: instance_method, name: unloaded_patch, source_gem: not_loaded}
    YAML
  end

  def test_check_warns_about_stale_decisions_without_writing
    seed_stale_decisions
    before = project_state

    stdout, stderr, status = run_cli("check", "--format", "json")

    assert_equal 0, status.exitstatus, stdout + stderr
    stale = JSON.parse(stdout).fetch("violations").select { |v| v["status"].to_s.start_with?("stale_") }
    assert_equal %w[stale_approval stale_todo], stale.map { |v| v["status"] }.sort
    assert_equal %w[disappeared_patch old_patch], stale.map { |v| v["name"] }.sort
    assert_equal before, project_state
    File.write(File.join(@tmpdir, ".monkey_control.yml"), "bootstrap: rails\nstrict_todo: true\n")
    assert_equal 0, run_cli("check").last.exitstatus
    File.write(File.join(@tmpdir, ".monkey_control.yml"), "bootstrap: rails\nstrict_stale: true\n")
    assert_equal 1, run_cli("check").last.exitstatus
    assert_equal 0, run_cli("check", "--no-strict").last.exitstatus
  end

  def test_check_and_the_evaluation_api_report_identical_findings_and_gate
    seed_stale_decisions
    append_boot("class Hash; def evaluation_parity; end; end\n")
    write_config("bootstrap: rails\nstrict_stale: true\n")
    script = File.join(@tmpdir, "evaluate.rb")
    File.write(script, <<~RUBY)
      require "monkey_control"
      result = MonkeyControl::Evaluation.new(app_root: Dir.pwd).call
      MonkeyControl::Reporter.new(io: $stdout, format: :json).report(result.findings)
      exit(result.failed? ? 1 : 0)
    RUBY

    check_stdout, check_stderr, check_status = run_cli("check", "--format", "json")
    api_stdout, api_stderr, api_status = Open3.capture3("ruby", "-I", File.expand_path("../../lib", __dir__),
      script, chdir: @tmpdir)

    assert_equal 1, check_status.exitstatus, check_stderr
    assert_equal check_status.exitstatus, api_status.exitstatus, api_stderr
    statuses = JSON.parse(check_stdout).fetch("violations").map { |v| v.fetch("status", "unapproved") }
    assert_includes statuses, "unapproved"
    assert_includes statuses, "stale_approval"
    assert_equal check_stdout, api_stdout
  end

  def test_review_prunes_only_eligible_filtered_decisions_and_is_stable
    seed_stale_decisions

    stdout, stderr, status = run_cli("review", "--prune", "--class", "Array", input: "q\n")

    assert_equal 0, status.exitstatus, stderr
    assert_includes stdout, "1 unused decision(s) pruned."
    entries = YAML.safe_load_file(File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")).fetch("entries")
    assert_equal ["dummy_rails_app_sum_squares"], entries.map { |e| e["name"] }
    assert_equal 2, YAML.safe_load_file(File.join(@tmpdir, ".monkey_control", "todo.yml")).fetch("entries").length
    before = project_state
    assert_equal 0, run_cli("review", "--prune", "--class", "Array").last.exitstatus
    assert_equal before, project_state

    assert_equal 0, run_cli("init", "--force", "--preset", "none", "--prune").last.exitstatus
    todo = YAML.safe_load_file(File.join(@tmpdir, ".monkey_control", "todo.yml")).fetch("entries")
    assert_equal ["unloaded_patch"], todo.map { |e| e["name"] }
  end

  def test_other_runtime_approvals_and_unscanned_targets_are_not_stale
    seed_stale_decisions
    path = File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")
    body = YAML.safe_load_file(path)
    body["ruby"] = "0.0.0"
    body["entries"] << {"class" => "NotLoaded", "type" => "instance_method", "name" => "old"}
    File.write(path, body.to_yaml)
    original = File.read(path)

    refute reported.any? { |v| v["status"] == "stale_approval" }
    assert_equal 0, run_cli("review", "--prune", input: "q\n").last.exitstatus
    assert_equal original, File.read(path)
  end

  def test_failed_boot_does_not_save_pruning
    seed_stale_decisions
    File.write(File.join(@tmpdir, "config", "environment.rb"), "raise 'boot failed'\n")
    before = project_state

    %w[check review init].each do |command|
      args = case command
      when "init" then ["--force", "--preset", "none", "--prune"]
      when "review" then ["--prune"]
      else []
      end

      _stdout, stderr, status = run_cli(command, *args)
      assert_equal 2, status.exitstatus, stderr
      assert_equal before, project_state
    end
  end

  def test_invalid_stored_types_are_user_errors
    seed_stale_decisions
    paths = [
      File.join(@tmpdir, ".monkey_control", "allowed", "application.yml"),
      File.join(@tmpdir, ".monkey_control", "todo.yml")
    ]
    paths.each do |path|
      original = File.read(path)
      File.write(path, original.sub("instance_method", "instance_methods").sub("singleton_method", "singleton_methods"))
      before = project_state
      _stdout, stderr, status = run_cli("check")
      assert_equal 2, status.exitstatus, stderr
      assert_includes stderr, "Invalid patch type"
      assert_equal before, project_state
      File.write(path, original)
    end
  end

  def test_check_rejects_unsupported_or_malformed_allowlist_files
    write_config("bootstrap: rails\n")
    dir = File.join(@tmpdir, ".monkey_control", "allowed")
    FileUtils.mkdir_p(dir)
    path = File.join(dir, "application.yml")
    entry = "  - {class: Array, type: instance_method, name: dummy_rails_app_sum_squares}\n"
    {
      "version: 2\nentries:\n#{entry}" => "Unrecognized allowlist schema in #{path}; expected version 1 with an entries array.",
      "version: 1\n" => "Unrecognized allowlist schema",
      "version: 1\nentries: {}\n" => "Unrecognized allowlist schema",
      "" => "Unrecognized allowlist schema",
      "version: 1\nentries:\n#{entry.sub("}", ", origin: core}")}" => 'Invalid approval origin "core"',
      "version: 1\nentries:\n  - {class: Array, type: instance_method}\n" =>
        "Malformed allowlist file #{path}: entry 1 must be a mapping with class, type, name.",
      "version: 1\nentries:\n  - {class: Array, type: instance_method, name: ghost, source_location: true}\n" =>
        "Invalid source_location true in allowlist file #{path}: entry 1; expected null or [path, line]."
    }.each do |body, message|
      File.write(path, body)

      stdout, stderr, status = run_cli("check")

      assert_equal 2, status.exitstatus, "#{body.inspect}: #{stdout}#{stderr}"
      assert_includes stderr, message
    end
  end

  def test_init_rejects_unsupported_baseline_schema
    seed_baseline([patch_entry])
    path = Dir.glob(File.join(@tmpdir, "baselines", "*.yml")).first
    File.write(path, {"version" => 2, "entries" => [patch_entry]}.to_yaml)
    before = project_state

    _stdout, stderr, status = run_cli("init", "--preset", "rails")

    assert_equal 2, status.exitstatus, stderr
    assert_includes stderr, "Unrecognized baseline schema in #{path}; expected version 1 with an entries array."
    assert_equal before, project_state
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

  def test_built_gem_ruby_preset_covers_stock_libraries_but_not_application_patches
    require "rubygems/package"
    require "monkey_control/baseline_generator/stock_libraries"
    root = File.expand_path("../..", __dir__)
    profile = MonkeyControl::BaselineGenerator::StockLibraries.profile
    Dir.mktmpdir do |dir|
      package = File.join(dir, "monkey_control.gem")
      env = MonkeyControl::PristineRuby::CLEAN_ENV.merge(
        "GEM_PATH" => (Gem.path + [Gem.default_dir]).uniq.join(File::PATH_SEPARATOR),
        "BUNDLE_PATH" => nil, "BUNDLE_DISABLE_SHARED_GEMS" => nil, "BUNDLE_IGNORE_CONFIG" => "1"
      )
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-S", "gem", "build",
        "monkey_control.gemspec", "--output", package, chdir: root)
      assert status.success?, stderr
      spec = Gem::Package.new(package).spec
      Gem::Package.new(package).extract_files(File.join(dir, "tool"))
      tool = File.join(dir, "tool")
      File.write(File.join(tool, "monkey_control.gemspec"), spec.to_ruby)
      gem_home = File.join(dir, "gems")
      isolate = <<~RUBY
        require "fileutils"
        home = #{gem_home.dump}
        specs = #{profile.fetch("gems").inspect}.filter_map do |name, version|
          available = Gem::Specification.find_all_by_name(name, version)
          next if available.any?(&:default_gem?)
          Gem::Specification.find_by_name(name, version)
        end
        specs += [
          Gem::Specification.find_by_name("thor", "~> 1.3"),
          Gem::Specification.find_by_name("prism", ">= 1.4", "< 3")
        ]
        FileUtils.mkdir_p([File.join(home, "gems"), File.join(home, "specifications")])
        specs.uniq.each do |spec|
          FileUtils.cp_r(spec.full_gem_path, File.join(home, "gems", spec.full_name))
          path = File.join(home, "specifications", "\#{spec.full_name}.gemspec")
          File.write(path, spec.to_ruby)
          if File.directory?(spec.extension_dir)
            extension = Gem::Specification.load(path).extension_dir
            FileUtils.mkdir_p(File.dirname(extension))
            FileUtils.cp_r(spec.extension_dir, extension)
          end
        end
      RUBY
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", isolate)
      assert status.success?, stderr
      app = File.join(dir, "app")
      FileUtils.mkdir_p(app)
      boot = File.join(app, "boot.rb")
      File.write(boot, "require 'tmpdir'\n")
      File.write(File.join(app, "Gemfile"), <<~RUBY)
        source "https://rubygems.org"
        gem "monkey_control", path: #{tool.dump}, require: ["monkey_control", #{boot.dump}]
      RUBY
      bundled = Gem::Specification.load(Dir.glob(File.join(Gem.default_specifications_dir, "bundler-*.gemspec")).first)
      launcher = "gem 'bundler', #{bundled.version.to_s.dump}; load #{File.join(bundled.full_gem_path, "exe/bundle").dump}"
      bundle = [RbConfig.ruby, "-e", launcher, "--"]
      env = env.merge("BUNDLE_GEMFILE" => File.join(app, "Gemfile"), "GEM_HOME" => gem_home, "GEM_PATH" => gem_home)
      _stdout, stderr, status = Open3.capture3(env, *bundle, "lock", "--local", chdir: app)
      assert status.success?, stderr
      cli = ->(*args) { Open3.capture3(env, *bundle, "exec", RbConfig.ruby, File.join(tool, "exe/monkey_control"), *args, chdir: app) }
      _stdout, stderr, status = cli.call("init", "--preset", "ruby")
      assert status.success?, stderr
      stdout, stderr, status = cli.call("check", "--format", "json")
      assert status.success?, "#{stdout}\n#{stderr}"
      assert_empty JSON.parse(stdout).fetch("violations")
      copied = Dir.glob(File.join(app, ".monkey_control/allowed/*.yml")).flat_map do |path|
        YAML.safe_load_file(path).fetch("entries")
      end
      assert copied.any? { |entry| entry["class"] == "IO" && entry["name"] == "pathconf" }
      refute copied.any? { |entry| entry["class"] == "IO" && entry["name"] == "raw" },
        "init must not copy io/console approvals into an app that has not loaded it"

      File.write(File.join(app, "Gemfile"), MonkeyControl::BaselineGenerator::StockLibraries.gemfile, mode: "a")
      _stdout, stderr, status = Open3.capture3(env, *bundle, "lock", "--local", chdir: app)
      assert status.success?, stderr
      [profile.fetch("requires").reverse, profile.fetch("requires")].each do |libraries|
        File.write(boot, libraries.map { |library| "require #{library.dump}" }.join("\n") + "\n")
        _stdout, stderr, status = cli.call("init", "--preset", "ruby", "--force")
        assert status.success?, stderr
        stdout, stderr, status = cli.call("check", "--format", "json")
        assert status.success?, "#{stdout}\n#{stderr}"
        assert_empty JSON.parse(stdout).fetch("violations")
      end

      File.write(boot, "\nclass String; def unrelated_app_patch; end; end\n", mode: "a")
      stdout, stderr, status = cli.call("check", "--format", "json")
      assert_equal 1, status.exitstatus, "#{stdout}\n#{stderr}"
      patch = find(JSON.parse(stdout).fetch("violations"), "String", "unrelated_app_patch")
      refute_nil patch
      assert_equal "application", patch.fetch("source_gem")
    end
  end

  def test_bundler_bootstrap_loads_the_gemfile_outside_bundle_exec
    Dir.mktmpdir do |app|
      FileUtils.mkdir_p(File.join(app, "patcher", "lib"))
      File.write(File.join(app, "Gemfile"), <<~RUBY)
        gem "monkey_control", path: #{File.expand_path("../..", __dir__).dump}
        gem "patcher", path: "patcher"
      RUBY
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
      File.write(File.join(app, ".monkey_control.yml"), "preset: ruby\nbootstrap: bundler\n")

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
    File.write(File.join(@tmpdir, "config", "environment.rb"), <<~RUBY, mode: "a")
      puts "booting"
      STDOUT.puts "direct boot output"
      require "logger"
      Logger.new(STDOUT).info("logger boot output")
    RUBY

    stdout, stderr, status = run_cli("check", "--format", "json")

    assert_includes [0, 1], status.exitstatus, "check crashed: #{stderr}"
    assert JSON.parse(stdout).key?("violations")
    assert_includes stderr, "booting"
    assert_includes stderr, "direct boot output"
    assert_includes stderr, "logger boot output"
  end

  def test_review_displays_the_patch_source_before_prompting
    write_config("bootstrap: rails\n")
    patch = find(reported, "Array", "dummy_rails_app_sum_squares")
    path, line = patch.fetch("source_location")

    stdout, stderr, status = run_cli("review", "--gem", "application", "--class", "Array", input: "q\n")

    assert status.success?, stderr
    assert_includes stdout, "#{path}:#{line}"
    assert_operator stdout.index("#{path}:#{line}"), :<, stdout.index("[a]llow")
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

  def allowed_entries(source = "application")
    path = File.join(@tmpdir, ".monkey_control/allowed", "#{source}.yml")
    YAML.safe_load_file(path).fetch("entries")
  end

  def todo_entries
    YAML.safe_load_file(File.join(@tmpdir, ".monkey_control/todo.yml")).fetch("entries")
  end

  def append_boot(code)
    File.write(File.join(@tmpdir, "config/environment.rb"), code, mode: "a")
  end

  def seed_baseline(entries, preset: "rails", rails: "8.0.0")
    dir = File.join(@tmpdir, "baselines")
    FileUtils.mkdir_p(dir)
    suffix = (preset == "rails") ? "-rails-8.0" : ""
    ruby_minor = RUBY_VERSION.split(".").first(2).join(".")
    File.write(File.join(dir, "ruby-#{ruby_minor}#{suffix}.yml"), {"entries" => entries}.to_yaml)
    baseline_setup = File.join(@tmpdir, "baseline_setup.rb")
    File.write(baseline_setup, <<~RUBY)
      require "monkey_control"
      MonkeyControl::Presets.register_baselines_dir(#{dir.dump})
      MonkeyControl::Presets.register_baselines_dir(#{dir.dump})
    RUBY
    append_boot(<<~RUBY)

      require #{baseline_setup.dump}
      module Rails; module VERSION; STRING = #{rails.dump}; end; end
    RUBY
  end

  def patch_entry(name = "dummy_rails_app_sum_squares", **overrides)
    {"class" => "Array", "type" => "instance_method", "name" => name,
     "source_gem" => "application"}.merge(overrides.transform_keys(&:to_s))
  end

  def test_init_current_seeds_observed_sources_without_blanket_exclusions
    append_boot("puts 'booting init'\n")
    stdout, stderr, status = run_cli("init", "--preset", "current")
    assert_equal 0, status.exitstatus, stderr
    assert_match(/allowed; 0 need review\./, stdout)
    refute_includes stdout, "Need review by source"
    refute_includes stdout, "Next:"
    refute_includes stdout, "booting init"
    assert_includes stderr, "booting init"
    config = YAML.safe_load_file(File.join(@tmpdir, ".monkey_control.yml"))
    assert_equal "rails", config["bootstrap"]
    assert_empty config.fetch("watch").fetch("exclude_gems")
    assert_includes allowed_entries.map { |e| e["name"] }, "dummy_rails_app_sum_squares"
    refute_includes allowed_entries.map { |e| e["class"] }, "FooClass"
    _stdout, stderr, status = run_cli("check")
    assert_equal 0, status.exitstatus, stderr

    append_boot("class Array; def later_application_patch; end; end\n")
    patch = find(reported, "Array", "later_application_patch")
    refute_nil patch
    assert_equal "application", patch["source_gem"]
  end

  def test_init_requires_explicit_preset_before_boot_or_writes
    append_boot("raise 'must not boot'\n")
    before = project_state
    _stdout, stderr, status = run_cli("init")
    assert_equal 2, status.exitstatus
    %w[none current ruby rails].each { |preset| assert_includes stderr, preset }
    refute_includes stderr, "must not boot"
    assert_equal before, project_state
  end

  def test_init_rejects_old_core_preset_before_boot_or_writes
    append_boot("raise 'must not boot'\n")
    before = project_state
    _stdout, stderr, status = run_cli("init", "--preset", "core")

    assert_equal 2, status.exitstatus, stderr
    assert_includes stderr, "--preset"
    assert_includes stderr, "ruby"
    refute_includes stderr, "must not boot"
    assert_equal before, project_state
  end

  def test_force_requires_explicit_preset_even_with_existing_selection
    write_config("preset: current\nbootstrap: rails\n")
    before = project_state
    _stdout, stderr, status = run_cli("init", "--force")
    assert_equal 2, status.exitstatus
    assert_includes stderr, "--preset"
    assert_equal before, project_state
  end

  def test_init_help_explains_every_choice
    stdout, stderr, status = run_cli("help", "init")
    assert_equal 0, status.exitstatus, stderr
    %w[none current ruby rails].each { |preset| assert_includes stdout, preset }
    refute_includes stdout, "Pro"
  end

  def test_init_none_approves_nothing_and_leaves_findings_for_review
    stdout, stderr, status = run_cli("init", "--preset", "none")
    assert_equal 0, status.exitstatus, stderr
    assert_match(/0 allowed/, stdout)
    assert_match(/^Need review by source:\n  \S+: \d+\n/, stdout)
    assert_match(/^  application: \d+$/, stdout)
    assert_includes stdout, "Next: run `monkey_control check` to list them, then `monkey_control review --gem SOURCE`"
    assert_equal "none", YAML.safe_load_file(File.join(@tmpdir, ".monkey_control.yml"))["preset"]
    Dir.glob(File.join(@tmpdir, ".monkey_control/allowed/*.yml")).each do |path|
      assert_empty YAML.safe_load_file(path).fetch("entries")
    end
    refute_nil find(reported, "Array", "dummy_rails_app_sum_squares")
  end

  def test_init_non_rails_requires_explicit_preset
    FileUtils.rm_r(File.join(@tmpdir, "config"))
    _stdout, stderr, status = run_cli("init")
    assert_equal 2, status.exitstatus, stderr
    refute File.exist?(File.join(@tmpdir, ".monkey_control.yml"))
    _stdout, stderr, status = run_cli("init", "--preset", "current")
    assert_equal 0, status.exitstatus, stderr
    config = YAML.safe_load_file(File.join(@tmpdir, ".monkey_control.yml"))
    assert_equal "bundler", config["bootstrap"]
    assert_equal "current", config["preset"]
    assert Dir.exist?(File.join(@tmpdir, ".monkey_control/allowed"))
  end

  def test_init_registered_rails_baseline_intersects_by_all_identity_fields
    append_boot(<<~RUBY)
      module PatchExtension; def example; end; end
      Array.extend(PatchExtension)
      class Array
        def wrong_source; end
        def wrong_type; end
        def wrong_class; end
        def not_in_baseline; end
      end
    RUBY
    seed_baseline([
      patch_entry,
      patch_entry("PatchExtension", type: "singleton_ancestor"),
      patch_entry("wrong_source", source_gem: "other"),
      patch_entry("wrong_type", type: "singleton_method"),
      patch_entry("wrong_class", class: "String"),
      patch_entry("not_observed")
    ])
    _stdout, stderr, status = run_cli("init", "--preset", "rails")
    assert_equal 0, status.exitstatus, stderr
    assert_equal "rails", YAML.safe_load_file(File.join(@tmpdir, ".monkey_control.yml"))["preset"]
    names = allowed_entries.map { |e| e["name"] }
    assert_equal %w[PatchExtension dummy_rails_app_sum_squares], names.sort
    assert_equal "singleton_ancestor", allowed_entries.find { |e| e["name"] == "PatchExtension" }["type"]
    violations = reported
    %w[wrong_source wrong_type wrong_class not_in_baseline].each do |name|
      refute_nil find(violations, "Array", name), "expected #{name} to need review"
    end
  end

  def test_preset_approvals_are_silent_and_init_cleans_them_automatically
    seed_baseline([patch_entry, patch_entry("never_loaded")], preset: "ruby")
    _stdout, stderr, status = run_cli("init", "--preset", "ruby")
    assert_equal 0, status.exitstatus, stderr
    assert_equal ["dummy_rails_app_sum_squares"], allowed_entries.map { |e| e["name"] }
    assert_equal "ruby", allowed_entries.first["origin"]
    path = File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")
    assert_equal 1, YAML.safe_load_file(path).fetch("version")
    append_boot("Array.send(:remove_method, :dummy_rails_app_sum_squares)\n")
    write_config("preset: ruby\nbootstrap: rails\nstrict_stale: true\nwatch:\n  exclude_gems: [ruby-stdlib, unknown, native-extension, json, bundler]\n")
    before = project_state
    stdout, stderr, status = run_cli("check", "--format", "json")
    assert_equal 0, status.exitstatus, stdout + stderr
    assert_empty JSON.parse(stdout).fetch("violations")
    assert_equal before, project_state

    data = YAML.safe_load_file(path)
    data["entries"] << patch_entry("user_approval", origin: "explicit").except("source_gem")
    File.write(path, data.to_yaml)
    assert_equal ["user_approval"], reported.select { |v| v["status"] == "stale_approval" }.map { |v| v["name"] }

    _stdout, stderr, status = run_cli("init", "--force", "--preset", "ruby")
    assert_equal 0, status.exitstatus, stderr
    assert_equal ["user_approval"], allowed_entries.map { |e| e["name"] }
  end

  def test_refresh_preserves_preset_origin_and_silent_cleanup
    seed_baseline([patch_entry], preset: "ruby")
    _stdout, stderr, status = run_cli("init", "--preset", "ruby")
    assert_equal 0, status.exitstatus, stderr
    write_config("preset: ruby\nbootstrap: rails\ntrack_changes: true\nstrict_stale: true\n")
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application",
      "--batch", "allow", "--refresh-fingerprints")
    assert_equal 0, status.exitstatus, stderr
    assert_equal "ruby", allowed_entries.first["origin"]
    append_boot("class Array; def dummy_rails_app_sum_squares; :changed; end; end\n")
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    assert_equal "ruby", allowed_entries.first["origin"]
    append_boot("Array.send(:remove_method, :dummy_rails_app_sum_squares)\n")
    refute reported.any? { |v| v["status"] == "stale_approval" }
  end

  def test_automatic_cleanup_does_not_retag_other_runtime_files
    seed_baseline([patch_entry], preset: "ruby")
    _stdout, stderr, status = run_cli("init", "--preset", "ruby")
    assert_equal 0, status.exitstatus, stderr
    path = File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")
    data = YAML.safe_load_file(path)
    data["ruby"] = "0.0.0"
    data["entries"] << patch_entry("preset_gone", origin: "ruby").except("source_gem")
    data["entries"] << patch_entry("user_gone", origin: "explicit").except("source_gem")
    File.write(path, data.to_yaml)
    before = File.read(path)
    _stdout, stderr, status = run_cli("review", "--class", "Array", input: "q\n")
    assert_equal 0, status.exitstatus, stderr
    assert_equal before, File.read(path)
    refute reported.any? { |v| v["status"] == "stale_approval" }
  end

  def test_refresh_preserves_unclassified_legacy_origin
    # No Rails baseline supports Rails 7.1, so the origin can't be classified.
    seed_baseline([patch_entry], preset: "ruby", rails: "7.1.0")
    _stdout, stderr, status = run_cli("init", "--preset", "ruby")
    assert_equal 0, status.exitstatus, stderr
    path = File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")
    data = YAML.safe_load_file(path)
    data["entries"].each { |entry| entry.delete("origin") }
    File.write(path, data.to_yaml)
    write_config("preset: rails\nbootstrap: rails\ntrack_changes: true\nstrict_stale: true\n")
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application",
      "--batch", "allow", "--refresh-fingerprints")
    assert_equal 0, status.exitstatus, stderr
    refute allowed_entries.first.key?("origin")
    append_boot("Array.send(:remove_method, :dummy_rails_app_sum_squares)\n")
    refute reported.any? { |v| v["status"] == "stale_approval" }
  end

  def test_refresh_preserves_legacy_origin_from_another_runtime
    seed_baseline([patch_entry], preset: "ruby")
    _stdout, stderr, status = run_cli("init", "--preset", "ruby")
    assert_equal 0, status.exitstatus, stderr
    path = File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")
    data = YAML.safe_load_file(path)
    data["ruby"] = "0.0.0"
    data["entries"].each { |entry| entry.delete("origin") }
    File.write(path, data.to_yaml)
    write_config("preset: ruby\nbootstrap: rails\ntrack_changes: true\n")
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application",
      "--batch", "allow", "--refresh-fingerprints")
    assert_equal 0, status.exitstatus, stderr
    refute allowed_entries.first.key?("origin")
  end

  def test_explicit_fingerprint_precedes_a_later_preset_duplicate
    tracking_config
    approve_tracked_patch
    path = File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")
    data = YAML.safe_load_file(path)
    explicit = data["entries"].first
    data["entries"] << explicit.except("implementation").merge("origin" => "ruby",
      "source_location" => explicit["source_location"]&.dup)
    File.write(path, data.to_yaml)
    change_tracked_patch
    changed = find(reported, "Array", "dummy_rails_app_sum_squares")
    refute_nil changed
    assert_equal "changed", changed["status"]
    assert_equal explicit["implementation"], changed["previous_implementation"]
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application",
      "--batch", "allow", "--refresh-fingerprints")
    assert_equal 0, status.exitstatus, stderr
    assert_equal ["explicit"], allowed_entries.map { |entry| entry["origin"] }
  end

  def test_legacy_duplicate_migration_preserves_indexed_preset_fingerprint
    seed_baseline([patch_entry], preset: "ruby")
    tracking_config
    approve_tracked_patch
    path = File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")
    data = YAML.safe_load_file(path)
    managed = data["entries"].first.merge("origin" => "ruby")
    legacy = managed.except("origin", "implementation").merge("source_location" => managed["source_location"]&.dup)
    data["entries"] = [legacy, managed]
    File.write(path, data.to_yaml)
    write_config("preset: ruby\nbootstrap: rails\ntrack_changes: true\n")
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application", input: "q\n")
    assert_equal 0, status.exitstatus, stderr
    entries = allowed_entries
    assert_equal 2, entries.length
    assert_equal %w[ruby ruby], entries.map { |entry| entry["origin"] }
    assert_equal managed["implementation"], entries.last["implementation"]
    change_tracked_patch
    assert_equal "changed", find(reported, "Array", "dummy_rails_app_sum_squares")["status"]
  end

  def test_legacy_preset_approvals_are_inferred_and_review_cleans_them
    seed_baseline([patch_entry])
    _stdout, stderr, status = run_cli("init", "--preset", "rails")
    assert_equal 0, status.exitstatus, stderr
    path = File.join(@tmpdir, ".monkey_control", "allowed", "application.yml")
    data = YAML.safe_load_file(path)
    data["entries"].each { |entry| entry.delete("origin") }
    data["entries"] << patch_entry("user_approval", origin: "explicit").except("source_gem")
    File.write(path, data.to_yaml)
    append_boot("Array.send(:remove_method, :dummy_rails_app_sum_squares)\n")
    assert_equal ["user_approval"], reported.select { |v| v["status"] == "stale_approval" }.map { |v| v["name"] }

    _stdout, stderr, status = run_cli("review", "--class", "Array", input: "q\n")
    assert_equal 0, status.exitstatus, stderr
    assert_equal ["user_approval"], allowed_entries.map { |e| e["name"] }
  end

  def test_init_ruby_uses_combined_baseline_too
    seed_baseline([patch_entry], preset: "ruby")
    _stdout, stderr, status = run_cli("init", "--preset", "ruby")
    assert_equal 0, status.exitstatus, stderr
    assert_equal ["dummy_rails_app_sum_squares"], allowed_entries.map { |e| e["name"] }
  end

  def test_init_ruby_uses_shipped_baseline
    FileUtils.rm_r(File.join(@tmpdir, "config"))
    FileUtils.rm_f(File.join(@tmpdir, "Gemfile.lock"))
    gemfile = File.join(@tmpdir, "Gemfile")
    File.write(gemfile, "source 'https://rubygems.org'\ngem 'monkey_control', path: #{File.expand_path("../..", __dir__).dump}\n")
    _stdout, stderr, status = run_cli("init", "--preset", "ruby",
      env: {"BUNDLE_GEMFILE" => gemfile, "BUNDLE_LOCKFILE" => nil, "BUNDLE_FROZEN" => nil})
    assert_equal 0, status.exitstatus, stderr
    assert_equal "ruby", YAML.safe_load_file(File.join(@tmpdir, ".monkey_control.yml"))["preset"]
    assert_includes allowed_entries("ruby-stdlib").map { |e| e["name"] }, "JSON"
  end

  def test_init_refuses_existing_config_before_boot
    write_config("bootstrap: rails\n")
    append_boot("raise 'must not boot'\n")
    before = project_state
    _stdout, stderr, status = run_cli("init", "--preset", "current")
    assert_equal 2, status.exitstatus
    assert_match(/existing|already exists/i, stderr)
    assert_equal before, project_state
  end

  def project_state
    Dir.glob(File.join(@tmpdir, "**", "*"), File::FNM_DOTMATCH)
      .select { |path| File.file?(path) }.to_h { |path| [path, File.binread(path)] }
  end

  def tracking_config(**options)
    write_config({"bootstrap" => "rails", "track_changes" => true}.merge(options.transform_keys(&:to_s)).to_yaml)
  end

  def approve_tracked_patch(*extra)
    stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application", "--batch", "allow", *extra)
    assert_equal 0, status.exitstatus, stdout + stderr
  end

  def change_tracked_patch
    path = File.join(@tmpdir, "config", "application.rb")
    File.write(path, File.read(path).sub("x * x", "x * x * x"))
  end

  def test_changed_approval_warns_without_writing_and_strict_settings_are_independent
    tracking_config(strict_todo: true)
    _stdout, stderr, status = run_cli("review", "--all", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    change_tracked_patch
    before = project_state
    stdout, stderr, status = run_cli("check", "--format", "json")
    assert_equal 0, status.exitstatus, stdout + stderr
    changed = find(JSON.parse(stdout)["violations"], "Array", "dummy_rails_app_sum_squares")
    assert_equal "changed", changed["status"]
    assert_equal "instance_method", changed["type"]
    assert changed["implementation"]["fingerprint"]
    refute_equal changed["previous_implementation"]["fingerprint"], changed["implementation"]["fingerprint"]
    assert_equal before, project_state

    tracking_config(strict_changes: true)
    _stdout, stderr, status = run_cli("check")
    assert_equal 1, status.exitstatus, stderr
    _stdout, stderr, status = run_cli("check", "--no-strict")
    assert_equal 0, status.exitstatus, stderr
    tracking_config(track_changes: false, strict_changes: true)
    assert_nil find(reported, "Array", "dummy_rails_app_sum_squares")
  end

  def test_reapproval_replaces_fingerprint_and_changed_todo_revokes_old_approval
    tracking_config
    approve_tracked_patch
    change_tracked_patch
    stdout, stderr, status = run_cli("review", "--class", "Array", input: "a\n")
    assert_equal 0, status.exitstatus, stderr
    assert_includes stdout, "changed"
    assert_includes stdout, "previous"
    assert_includes stdout, "current"
    matches = allowed_entries.select { |raw| raw["name"] == "dummy_rails_app_sum_squares" }
    assert_equal 1, matches.length
    assert_nil find(reported, "Array", "dummy_rails_app_sum_squares")

    append_boot("class Array; def dummy_rails_app_sum_squares; :changed_again; end; end\n")
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application", "--batch", "todo")
    assert_equal 0, status.exitstatus, stderr
    patch = find(reported, "Array", "dummy_rails_app_sum_squares")
    assert_equal "warning", patch["severity"]
    refute_equal "changed", patch["status"]
    refute allowed_entries.any? { |raw| raw["name"] == "dummy_rails_app_sum_squares" }
  end

  def test_legacy_approvals_need_explicit_refresh_before_change_tracking
    tracking_config(track_changes: false)
    approve_tracked_patch
    tracking_config
    change_tracked_patch
    before = project_state
    assert_nil find(reported, "Array", "dummy_rails_app_sum_squares")
    assert_equal before, project_state
    approve_tracked_patch("--refresh-fingerprints")
    assert allowed_entries.find { |raw| raw["name"] == "dummy_rails_app_sum_squares" }["implementation"]["fingerprint"]
    baseline = project_state
    approve_tracked_patch("--refresh-fingerprints")
    assert_equal baseline, project_state
    append_boot("class Array; def dummy_rails_app_sum_squares; :new_body; end; end\n")
    assert_equal "changed", find(reported, "Array", "dummy_rails_app_sum_squares")["status"]
  end

  def test_tracking_init_captures_sources_and_explains_unavailable_eval_coverage
    tracking_config
    append_boot('Array.class_eval("def unavailable_patch; :eval_body; end", "(eval)", 1)')
    _stdout, stderr, status = run_cli("init", "--preset", "current", "--force")
    assert_equal 0, status.exitstatus, stderr
    assert_includes stderr, "Change tracking unavailable for Array instance_method unavailable_patch"
    tracked = allowed_entries.find { |raw| raw["name"] == "dummy_rails_app_sum_squares" }
    assert tracked["implementation"]["fingerprint"]
    unavailable = allowed_entries("unknown").find { |raw| raw["name"] == "unavailable_patch" }
    assert unavailable["implementation"]["unavailable"]
    refute unavailable["implementation"].key?("fingerprint")
    before = project_state
    _stdout, stderr, status = run_cli("check")
    assert_equal 0, status.exitstatus, stderr
    assert_includes stderr, "Change tracking unavailable for Array instance_method unavailable_patch"
    assert_equal before, project_state
  end

  def test_init_failure_leaves_no_config_or_allowlist
    append_boot("raise 'broken boot'\n")
    before = project_state
    _stdout, stderr, status = run_cli("init", "--preset", "current")
    assert_equal 2, status.exitstatus
    assert_includes stderr, "broken boot"
    assert_equal before, project_state
    refute File.exist?(File.join(@tmpdir, ".monkey_control"))
  end

  def test_unsupported_rails_series_fails_with_free_guidance_without_writing_files
    append_boot("\nmodule Rails; module VERSION; STRING = '7.1.5'; end; end\n")
    before = project_state
    _stdout, stderr, status = run_cli("init", "--preset", "rails")
    assert_equal 2, status.exitstatus
    minor = RUBY_VERSION.split(".").first(2).join(".")
    assert_includes stderr, "No Rails baseline for Ruby #{RUBY_VERSION} with Rails 7.1.5"
    assert_includes stderr, "Ruby #{minor} with Rails 8.1"
    refute_includes stderr, "Pro"
    %w[none current].each { |preset| assert_includes stderr, "--preset #{preset}" }
    assert_equal before, project_state
    refute File.exist?(File.join(@tmpdir, ".monkey_control"))
  end

  def test_force_preserves_explicit_approvals_todo_and_config_exclusions
    write_config("preset: current\nbootstrap: rails\nwatch:\n  exclude_gems: [native-extension]\n")
    _stdout, stderr, status = run_cli("review", "--all", "--batch", "todo")
    assert_equal 0, status.exitstatus, stderr
    path = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(path)
    File.write(File.join(path, "old.yml"), {"entries" => [patch_entry("previous_approval")]}.to_yaml)
    debt = todo_entries
    _stdout, stderr, status = run_cli("init", "--force", "--preset", "current")
    assert_equal 0, status.exitstatus, stderr
    assert_equal ["previous_approval"], allowed_entries("old").map { |e| e["name"] }
    assert_equal debt, todo_entries
    assert_equal ["native-extension"], YAML.safe_load_file(File.join(@tmpdir, ".monkey_control.yml")).dig("watch", "exclude_gems")
    refute_nil find(reported, "Array", "dummy_rails_app_sum_squares")
  end

  def test_force_refuses_unrecognized_allowlist_files_without_deleting_them
    write_config("preset: current\nbootstrap: rails\n")
    dir = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "stale.txt"), "keep me")
    before = project_state
    _stdout, stderr, status = run_cli("init", "--force", "--preset", "current")
    assert_equal 2, status.exitstatus
    assert_match(/unrecognized|unexpected/i, stderr)
    assert_equal before, project_state
  end

  def test_force_refuses_arbitrary_yaml_in_allowed_without_changing_files
    write_config("preset: current\nbootstrap: rails\n")
    dir = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "stale.yml"), "generated_by_old_tool: true\n")
    before = project_state
    _stdout, stderr, status = run_cli("init", "--force", "--preset", "current")
    assert_equal 2, status.exitstatus
    assert_match(/unrecognized|invalid/i, stderr)
    assert_equal before, project_state
  end

  def test_review_accepts_one_patch_and_quit_saves_progress
    write_config("bootstrap: rails\n")
    append_boot("class Array; def z_later_patch; end; end\n")
    stdout, stderr, status = run_cli("review", "--class", "Array", input: "?\nbogus\na\nq\n")
    assert_equal 0, status.exitstatus, stderr
    assert_match(/allow.*todo.*skip.*quit/i, stdout)
    assert_match(/invalid/i, stdout)
    assert_equal ["dummy_rails_app_sum_squares"], allowed_entries.map { |e| e["name"] }
    assert_nil find(reported, "Array", "dummy_rails_app_sum_squares")
    refute_nil find(reported, "Array", "z_later_patch")
  end

  def test_removed_core_methods_are_reported_and_can_be_approved
    write_config("bootstrap: rails\n")
    append_boot("class String; remove_method :squeeze; end\nclass << File; undef_method :exist?; end\n" \
      "class Array; undef_method :frozen?; end\n" \
      "class Object; def dummy_rails_app_helper; end; end\nclass Integer; undef_method :dummy_rails_app_helper; end\n" \
      "class String; include Enumerable; undef_method :each_slice; end\nclass << ENV; undef_method :frozen?; end\n")

    violations = reported
    assert_equal "removed_instance_method", find(violations, "String", "squeeze")&.fetch("type")
    assert_equal "removed_singleton_method", find(violations, "File", "exist?")&.fetch("type")
    assert_equal "removed_instance_method", find(violations, "Array", "frozen?")&.fetch("type")
    assert_equal ["instance_method"], violations.select { |v| v["name"] == "dummy_rails_app_helper" }.map { |v| v["type"] }
    assert_nil find(violations, "String", "each_slice"), "String had no each_slice in plain Ruby"
    assert_equal "removed_singleton_method", find(violations, "ENV", "frozen?")&.fetch("type")

    _stdout, stderr, status = run_cli("review", "--gem", "unknown", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    assert_equal [%w[Array removed_instance_method frozen?], %w[ENV removed_singleton_method frozen?],
      %w[File removed_singleton_method exist?], %w[String removed_instance_method squeeze]],
      allowed_entries("unknown").map { |e| e.values_at("class", "type", "name") }.sort
    assert_empty reported.select { |v| v["source_gem"] == "unknown" }
  end

  def test_review_refuses_unrecognized_allowlist_on_eof_or_quit_without_changing_bytes
    write_config("bootstrap: rails\n")
    dir = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(dir)
    File.binwrite(File.join(dir, "application.yml"), "# legacy approvals\ngenerated_by_old_tool: true\n")
    before = project_state

    ["", "q\n"].each do |input|
      _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application", input: input)
      assert_equal before, project_state
      assert_equal 2, status.exitstatus
      assert_match(/unrecognized|invalid/i, stderr)
    end
  end

  def test_write_commands_preserve_future_allowlist_versions
    write_config("bootstrap: rails\n")
    dir = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "application.yml"), "version: 2\nentries: []\nfuture_metadata: keep\n")
    before = project_state

    [["review"], ["init", "--force", "--preset", "current"]].each do |args|
      stdout, stderr, status = run_cli(*args)

      assert_equal 2, status.exitstatus, stdout + stderr
      assert_equal before, project_state
    end
  end

  def test_review_refuses_allowlist_directories_and_symlinks_without_changing_files
    write_config("bootstrap: rails\n")
    dir = File.join(@tmpdir, ".monkey_control/allowed")
    FileUtils.mkdir_p(dir)
    path = File.join(dir, "application.yml")
    target = File.join(@tmpdir, "original.yml")
    File.write(target, "entries: []\n")

    [:directory, :symlink].each do |kind|
      (kind == :directory) ? Dir.mkdir(path) : File.symlink(target, path)
      before = project_state
      _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application", input: "a\n")
      assert_equal 2, status.exitstatus, stderr
      assert_match(/unrecognized|invalid/i, stderr)
      assert_equal before, project_state
      assert File.symlink?(path) if kind == :symlink
      (kind == :directory) ? Dir.rmdir(path) : File.unlink(path)
    end
  end

  def test_review_refuses_a_symlinked_allowlist_directory
    write_config("bootstrap: rails\n")
    target = File.join(@tmpdir, "original")
    FileUtils.mkdir_p(target)
    File.write(File.join(target, "application.yml"), "entries: []\n")
    FileUtils.mkdir_p(File.join(@tmpdir, ".monkey_control"))
    File.symlink(target, File.join(@tmpdir, ".monkey_control/allowed"))
    before = project_state

    _stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application", input: "a\n")

    assert_equal before, project_state
    assert_equal 2, status.exitstatus, stderr
    assert_match(/unrecognized|invalid/i, stderr)
  end

  def test_review_eof_and_skip_do_not_approve_patches
    write_config("bootstrap: rails\n")
    stdout, stderr, status = run_cli("review", "--class", "Array", input: "")
    assert_equal 0, status.exitstatus, stderr
    assert_includes stdout, "dummy_rails_app_sum_squares"
    _stdout, stderr, status = run_cli("review", "--class", "Array", input: "s\n")
    assert_equal 0, status.exitstatus, stderr
    refute_nil find(reported, "Array", "dummy_rails_app_sum_squares")
  end

  def test_review_preserves_unrecognized_todo_schemas
    write_config("bootstrap: rails\n")
    path = File.join(@tmpdir, ".monkey_control", "todo.yml")
    FileUtils.mkdir_p(File.dirname(path))
    ["generated_by_old_tool: true\n", "version: 2\nentries: []\n"].each do |original|
      File.write(path, original)

      stdout, stderr, status = run_cli("review")

      assert_equal 2, status.exitstatus, stdout + stderr
      assert_includes stderr, "todo"
      assert_equal original, File.read(path)
    end
  end

  def test_review_eof_saves_prior_decisions
    write_config("bootstrap: rails\n")
    append_boot("class Array; def z_later_patch; end; end\n")
    _stdout, stderr, status = run_cli("review", "--class", "Array", input: "a\n")
    assert_equal 0, status.exitstatus, stderr
    assert_equal ["dummy_rails_app_sum_squares"], allowed_entries.map { |e| e["name"] }
    refute_nil find(reported, "Array", "z_later_patch")
  end

  def test_review_todo_is_deduplicated_and_promoting_it_removes_debt
    _stdout, stderr, status = run_cli("init", "--preset", "current")
    assert_equal 0, status.exitstatus, stderr
    append_boot("class Array; def later_application_patch; end; end\n")
    2.times do
      _stdout, stderr, status = run_cli("review", "--class", "Array", input: "t\n")
      assert_equal 0, status.exitstatus, stderr
    end

    assert_equal ["later_application_patch"], todo_entries.map { |e| e["name"] }
    timestamp = todo_entries.first.fetch("added_at")
    refute_empty timestamp
    patch = find(reported, "Array", "later_application_patch")
    refute_nil patch
    assert_equal "warning", patch["severity"]
    _stdout, stderr, status = run_cli("check")
    assert_equal 0, status.exitstatus, stderr
    File.write(File.join(@tmpdir, ".monkey_control.yml"), "strict_todo: true\n", mode: "a")
    _stdout, stderr, status = run_cli("check")
    assert_equal 1, status.exitstatus, stderr
    _stdout, stderr, status = run_cli("review", "--gem", "application", "--batch", "todo")
    assert_equal 0, status.exitstatus, stderr
    assert_equal timestamp, todo_entries.first.fetch("added_at")
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    assert_empty todo_entries
    assert_empty reported
  end

  def test_visibility_changes_round_trip_through_review_todo_and_approvals
    _stdout, stderr, status = run_cli("init", "--preset", "current")
    assert_equal 0, status.exitstatus, stderr
    append_boot("class String; private :swapcase; end\n")

    patch = find(reported, "String", "swapcase")
    refute_nil patch
    assert_equal "instance_method_visibility_private", patch["type"]
    assert_equal "unknown", patch["source_gem"]
    assert_nil patch["source_location"]
    stdout, stderr, status = run_cli("check")
    assert_equal 1, status.exitstatus, stderr
    assert_includes stdout, "String#swapcase (visibility: private)"

    _stdout, stderr, status = run_cli("review", "--class", "String", "--gem", "unknown", "--batch", "todo")
    assert_equal 0, status.exitstatus, stderr
    assert_equal "instance_method_visibility_private", todo_entries.first["type"]
    assert_equal "warning", find(reported, "String", "swapcase")["severity"]
    _stdout, stderr, status = run_cli("check")
    assert_equal 0, status.exitstatus, stderr

    _stdout, stderr, status = run_cli("review", "--class", "String", "--gem", "unknown", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    assert_empty todo_entries
    assert_equal "instance_method_visibility_private", allowed_entries("unknown").first["type"]
    assert_empty reported

    append_boot("class String; protected :swapcase; end\n")
    assert_equal "instance_method_visibility_protected", find(reported, "String", "swapcase")["type"]
  end

  def test_init_current_accepts_existing_visibility_changes
    append_boot("class String; public :initialize; end\n")
    _stdout, stderr, status = run_cli("init", "--preset", "current")
    assert_equal 0, status.exitstatus, stderr
    assert allowed_entries("unknown").any? { |entry| entry["type"] == "instance_method_visibility_public" && entry["name"] == "initialize" }
    assert_empty reported
  end

  def test_private_class_method_and_module_function_visibility
    write_config("bootstrap: rails\n")
    append_boot(<<~RUBY)
      module Process; private_class_method :pid; end
      module Kernel; module_function :then; end
    RUBY
    patches = reported
    pid = find(patches, "Process", "pid")
    refute_nil pid
    assert_equal "singleton_method_visibility_private", pid["type"]
    kernel = patches.select { |entry| entry["class"] == "Kernel" && entry["name"] == "then" }
    assert_includes kernel.map { |entry| entry["type"] }, "instance_method_visibility_private"
    assert_equal ["instance_method_visibility_private"], kernel.map { |entry| entry["type"] }
  end

  def append_duplicate_anonymous_patches
    append_boot(<<~RUBY)
      class Array
        remove_method :dummy_rails_app_sum_squares
        include(Module.new do
          def duplicate_application_patch; end
        end)
        include(Module.new do
          def duplicate_application_patch; end
        end)
      end
    RUBY
  end

  def test_review_prompts_once_per_persisted_identity_for_shadowed_anonymous_methods
    write_config("bootstrap: rails\n")
    append_duplicate_anonymous_patches
    duplicates = reported.select { |entry| entry["class"] == "Array" && entry["name"] == "duplicate_application_patch" }
    assert_equal 2, duplicates.length
    assert_equal 2, duplicates.map { |entry| entry["source_location"] }.uniq.length

    stdout, stderr, status = run_cli("review", "--class", "Array", "--gem", "application", input: "a\nt\n")

    assert_equal 0, status.exitstatus, stderr
    assert_equal 1, stdout.scan("[a]llow").length
    assert_equal ["duplicate_application_patch"], allowed_entries.map { |entry| entry["name"] }
    assert_empty todo_entries
  end

  def test_init_allows_shadowed_anonymous_methods_once_per_persisted_identity
    append_duplicate_anonymous_patches

    _stdout, stderr, status = run_cli("init", "--preset", "current")

    assert_equal 0, status.exitstatus, stderr
    assert_equal ["duplicate_application_patch"], allowed_entries.map { |entry| entry["name"] }
  end

  def test_review_filters_intersect_and_batch_allow_accepts_all_matching_items
    write_config("bootstrap: rails\n")
    append_boot("class String; def other_class_patch; end; end\n")
    _stdout, stderr, status = run_cli("review", "--gem", "other", "--class", "Array", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    refute_nil find(reported, "Array", "dummy_rails_app_sum_squares")
    _stdout, stderr, status = run_cli("review", "--gem", "application", "--class", "Array", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    assert_nil find(reported, "Array", "dummy_rails_app_sum_squares")
    refute_nil find(reported, "String", "other_class_patch")
  end

  def test_review_promotes_singleton_mixin_todo_without_removing_unrelated_debt
    write_config("bootstrap: rails\n")
    append_boot(<<~RUBY)
      module PatchExtension; def example; end; end
      Array.extend(PatchExtension)
      class String; def unrelated_patch; end; end
    RUBY
    _stdout, stderr, status = run_cli("review", "--all", "--batch", "todo")
    assert_equal 0, status.exitstatus, stderr
    mixin = todo_entries.find { |entry| entry["class"] == "Array" && entry["type"] == "singleton_ancestor" }
    refute_nil mixin
    assert_equal "PatchExtension", mixin["name"]
    _stdout, stderr, status = run_cli("review", "--class", "Array", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    refute todo_entries.any? { |entry| entry["class"] == "Array" }
    assert todo_entries.any? { |entry| entry["name"] == "unrelated_patch" }
    assert allowed_entries.any? { |entry| entry["type"] == "singleton_ancestor" && entry["name"] == "PatchExtension" }
    assert_empty reported.select { |entry| entry["class"] == "Array" }
  end

  def test_patches_of_global_objects_are_reported_and_can_be_approved
    write_config("bootstrap: rails\n")
    append_boot(<<~RUBY)
      def ENV.app_flag; end
      def STDOUT.app_log; end
      module MainHelpers; end
      extend MainHelpers
    RUBY

    stdout, _stderr, status = run_cli("check")
    assert_equal 1, status.exitstatus, stdout
    assert_match(/ENV\.app_flag/, stdout)
    assert_match(/STDOUT\.app_log/, stdout)
    assert_match(/main\.singleton_class <- MainHelpers/, stdout)
    assert_equal "application", find(reported, "ENV", "app_flag")["source_gem"]

    _stdout, stderr, status = run_cli("review", "--class", "ENV", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    assert_equal [%w[ENV singleton_method app_flag]], allowed_entries.map { |entry| entry.values_at("class", "type", "name") }
    assert_nil find(reported, "ENV", "app_flag")
    refute_nil find(reported, "main", "MainHelpers")
  end

  def test_review_explicit_all_allows_unfiltered_batch
    write_config("bootstrap: rails\n")
    _stdout, stderr, status = run_cli("review", "--all", "--batch", "allow")
    assert_equal 0, status.exitstatus, stderr
    assert_empty reported
    stdout, _stderr, status = run_cli("help", "review")
    assert_equal 0, status.exitstatus
    assert_match(/--all/, stdout)
    assert_match(/unfiltered/i, stdout)
  end

  def test_review_rejects_unsafe_or_invalid_batch_before_boot
    write_config("bootstrap: rails\n")
    append_boot("raise 'must not boot'\n")
    [["--batch", "allow"], ["--gem", "", "--batch", "todo"], ["--all", "--batch", "invalid"]].each do |args|
      _stdout, stderr, status = run_cli("review", *args)
      assert_equal 2, status.exitstatus
      assert_match(/--gem|--class|--all|--batch/, stderr)
      refute_includes stderr, "must not boot"
    end
  end

  def test_review_respects_excluded_sources
    write_config("bootstrap: rails\nwatch:\n  exclude_gems: [application]\n")
    stdout, stderr, status = run_cli("review", "--gem", "application", input: "a\n")
    assert_equal 0, status.exitstatus, stderr
    refute_includes stdout, "dummy_rails_app_sum_squares"
    refute File.exist?(File.join(@tmpdir, ".monkey_control/allowed/application.yml"))
  end

  def test_boot_failure_preserves_existing_files_for_force_init_and_review
    _stdout, stderr, status = run_cli("init", "--preset", "current")
    assert_equal 0, status.exitstatus, stderr
    append_boot("raise 'broken boot'\n")
    before = project_state
    [["init", "--force", "--preset", "current"], ["review", "--all", "--batch", "allow"]].each do |args|
      _stdout, stderr, status = run_cli(*args)
      assert_equal 2, status.exitstatus
      assert_includes stderr, "broken boot"
      assert_equal before, project_state
    end
  end
end
