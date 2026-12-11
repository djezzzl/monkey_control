# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"
require "rubygems/package"
require "rubygems/installer"
require "pty"

class MonkeyControl::BundleReexecTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  EXE = File.join(ROOT, "exe/monkey_control")

  def setup
    @app = Dir.mktmpdir("bundle-reexec-", __dir__)
    @env = MonkeyControl::PristineRuby::CLEAN_ENV.merge("BUNDLE_IGNORE_CONFIG" => "1",
      "BUNDLE_LOCKFILE_CHECKSUMS" => "false")
    @gemfile = File.join(@app, "Gemfile")
    @thor = Gem.loaded_specs.fetch("thor") { Gem::Specification.find_by_name("thor") }
    File.write(@gemfile, <<~RUBY)
      gem "monkey_control", path: #{ROOT.dump}
      gem "thor", "= #{@thor.version}"
      gem "prism", "= #{Gem.loaded_specs.fetch("prism").version}"
    RUBY
    _stdout, stderr, status = ruby("-rbundler", "-e", "Bundler.definition.lock")
    assert status.success?, stderr
  end

  def teardown
    FileUtils.remove_entry(@app)
  end

  def ruby(*args, env: {}, chdir: @app, input: "")
    Open3.capture3(@env.merge(env), RbConfig.ruby, "-I", File.join(ROOT, "lib"),
      *args, chdir: chdir, stdin_data: input)
  end

  def install_conflicting_thor
    install_gem_copy(@thor, "1.99.0")
  end

  def install_gem_copy(original, version)
    build = File.join(@app, "build", original.name)
    FileUtils.mkdir_p(build)
    FileUtils.cp_r(File.join(original.full_gem_path, "lib"), build)
    yield build if block_given?
    spec = original.dup
    spec.version = version
    spec.executables = []
    spec.files = Dir.chdir(build) { Dir["lib/**/*"].select { |path| File.file?(path) } }
    package = File.join(build, "#{spec.name}.gem")
    Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) do
      Dir.chdir(build) { Gem::Package.build(spec, true, false, package) }
      Gem::Installer.at(package, install_dir: File.join(@app, "gems"), ignore_dependencies: true).install
    end
    @env["GEM_PATH"] = ([File.join(@app, "gems")] + Gem.path + [original.base_dir]).uniq.join(File::PATH_SEPARATOR)
  end

  def add_installed_dependencies(gem_home)
    Gem.loaded_specs.each_value do |spec|
      next if %w[bundler monkey_control].include?(spec.name)

      FileUtils.ln_s(spec.loaded_from, File.join(gem_home, "specifications", "#{spec.full_name}.gemspec"))
      FileUtils.ln_s(spec.full_gem_path, File.join(gem_home, "gems", spec.full_name))
      next unless File.directory?(spec.extension_dir)

      extension = File.join(gem_home, "extensions", Gem::Platform.local.to_s, Gem.extension_api_version, spec.full_name)
      FileUtils.mkdir_p(File.dirname(extension))
      FileUtils.ln_s(spec.extension_dir, extension)
    end
  end

  def test_reexec_discards_a_real_ambient_activation_before_loading_the_cli
    install_conflicting_thor
    File.write(File.join(@app, ".monkey_control.yml"), "preset: core\nbootstrap: bundler\n")
    preload = <<~RUBY
      gem "thor", "1.99.0"
      require "thor"
      warn "ambient thor: \#{Gem.loaded_specs.fetch("thor").version}"
      load ARGV.shift
    RUBY
    stdout, stderr, status = ruby("-e", preload, EXE, "check", "--format", "json")

    assert_includes stderr, "ambient thor: 1.99.0"
    assert_includes [0, 1], status.exitstatus, stderr
    assert JSON.parse(stdout).key?("violations"), stderr
    refute_includes stderr, "already activated"
  end

  def test_explicit_gemfile_is_not_mistaken_for_an_active_bundle
    install_conflicting_thor
    custom = File.join(@app, "Appfile")
    FileUtils.mv(@gemfile, custom)
    FileUtils.mv("#{@gemfile}.lock", "#{custom}.lock")
    File.write(File.join(@app, ".monkey_control.yml"), "preset: core\nbootstrap: bundler\n")
    stdout, stderr, status = ruby("-e", <<~RUBY, EXE, "check", "--format", "json", env: {"BUNDLE_GEMFILE" => custom})
      gem "thor", "1.99.0"
      load ARGV.shift
    RUBY

    assert_includes [0, 1], status.exitstatus, stderr
    assert JSON.parse(stdout).key?("violations"), stderr
  end

  def test_gemfile_output_does_not_corrupt_the_json_report
    File.write(@gemfile, <<~RUBY, mode: "a")
      puts "Gemfile global stdout"
      STDOUT.puts "Gemfile direct stdout"
    RUBY
    File.write(File.join(@app, ".monkey_control.yml"), "preset: core\nbootstrap: bundler\n")

    stdout, stderr, status = ruby(EXE, "check", "--format", "json")

    assert_includes [0, 1], status.exitstatus, stderr
    assert_match(/\A\{/, stdout.lines.first)
    assert JSON.parse(stdout).key?("violations"), stderr
    assert_includes stderr, "Gemfile global stdout"
    assert_includes stderr, "Gemfile direct stdout"
  end

  def test_bundler_version_switch_preserves_report_stdout_and_current_ruby
    bundler = Gem.loaded_specs.fetch("bundler")
    version = "#{bundler.version.segments.take(2).join(".")}.999"
    install_gem_copy(bundler, version) do |build|
      version_file = File.join(build, "lib/bundler/version.rb")
      File.write(version_file, File.read(version_file).sub(/VERSION = "[^"]+"/, "VERSION = #{version.dump}"))
    end
    File.write(@gemfile, <<~RUBY, mode: "a")
      puts "bundler \#{Bundler::VERSION}"
      STDOUT.puts "Gemfile direct stdout"
    RUBY
    File.write(File.join(@app, ".monkey_control.yml"), "preset: core\nbootstrap: bundler\n")
    preload = File.join(@app, "original_bundler.rb")
    File.write(preload, <<~RUBY)
      gem "bundler", #{bundler.version.to_s.dump}
      require "bundler"
    RUBY
    bin = File.join(@app, "bin")
    FileUtils.mkdir_p(bin)
    File.write(File.join(bin, "ruby"), "#!/bin/sh\nexit 99\n")
    File.chmod(0o755, File.join(bin, "ruby"))
    bundle_path = File.join(@app, "bundle")
    scoped_gems = File.join(bundle_path, Bundler.ruby_scope)
    FileUtils.mkdir_p(File.dirname(scoped_gems))
    FileUtils.ln_s(File.join(@app, "gems"), scoped_gems)
    add_installed_dependencies(File.join(@app, "gems"))

    [[version, nil], [nil, nil], [nil, bundle_path]].each do |configured_version, configured_path|
      unless configured_version
        lockfile = "#{@gemfile}.lock"
        File.write(lockfile, File.read(lockfile).sub(/BUNDLED WITH\n\s+\S+/, "BUNDLED WITH\n   #{version}"))
      end
      # New RubyGems can select the desired version before Bundler can restart.
      stdout, stderr, status = ruby("-r", preload,
        "-r", File.join(ROOT, "lib/monkey_control/bundle_setup"), EXE, "check", "--format", "json",
        env: {"BUNDLE_VERSION" => configured_version, "BUNDLER_VERSION" => nil,
              "BUNDLER_ORIG_PATH" => nil,
              "BUNDLE_PATH" => configured_path,
              "GEM_PATH" => configured_path ? (Gem.path + [bundler.base_dir]).uniq.join(File::PATH_SEPARATOR) : @env["GEM_PATH"],
              "PATH" => "#{bin}#{File::PATH_SEPARATOR}#{ENV.fetch("PATH")}"})

      assert_includes [0, 1], status.exitstatus, stderr
      assert_match(/\A\{/, stdout.lines.first.to_s, stderr)
      assert JSON.parse(stdout).key?("violations"), stderr
      assert_includes stderr, "bundler #{version}"
      assert_includes stderr, "Gemfile direct stdout"
    end
  end

  def test_empty_bundler_version_setting_keeps_the_available_bundler
    stdout, stderr, status = ruby(EXE, "help", "check", env: {"BUNDLE_VERSION" => ""})

    assert status.success?, stderr
    assert_includes stdout, "--format"
  end

  def test_bundle_setup_precedes_inherited_preloads_and_preserves_ruby_options
    install_conflicting_thor
    preloads = File.join(@app, "preloads")
    FileUtils.mkdir_p(preloads)
    File.write(File.join(preloads, "ambient_thor.rb"), <<~RUBY)
      require "thor"
      File.open("versions", "a") { |file| file.puts Gem.loaded_specs.fetch("thor").version }
    RUBY
    File.write(File.join(preloads, "unrelated.rb"), <<~RUBY)
      at_exit do
        if defined?(MonkeyControl::CLI)
          state = [$VERBOSE, Encoding.default_external.name, Encoding.default_internal.name,
            ENV.fetch("RUBYOPT"), ENV.fetch("RUBYLIB"),
            ENV.keys.grep(/MONKEY_CONTROL/)]
          descendant = IO.popen([RbConfig.ruby, "-e", "print Marshal.dump([$VERBOSE, Encoding.default_internal.name, ENV.keys.grep(/MONKEY_CONTROL/)])"], &:read)
          File.binwrite("preload_state", Marshal.dump([state, Marshal.load(descendant)]))
        end
      end
    RUBY
    options = "-w -EUTF-8:UTF-8 -rambient_thor -r unrelated"
    stdout, stderr, status = ruby(EXE, "help", "check",
      env: {"RUBYOPT" => options, "RUBYLIB" => preloads})

    assert status.success?, stderr
    assert_includes stdout, "--format"
    assert_equal ["1.99.0", @thor.version.to_s, @thor.version.to_s],
      File.readlines(File.join(@app, "versions"), chomp: true)
    state, descendant = Marshal.load(File.binread(File.join(@app, "preload_state")))
    assert_equal [true, "UTF-8", "UTF-8"], state.take(3)
    assert_includes state[3], options
    assert_includes state[4].split(File::PATH_SEPARATOR), preloads
    assert_empty state[5]
    assert_equal [true, "UTF-8", []], descendant
  end

  def test_rubyopt_accepts_dashless_switches_before_bundle_activation
    install_conflicting_thor
    preload = File.join(@app, "dashless.rb")
    File.write(preload, <<~RUBY)
      require "thor"
      File.open("dashless_versions", "a") do |file|
        file.puts [Gem.loaded_specs.fetch("thor").version.to_s, $VERBOSE].inspect
      end
    RUBY

    stdout, stderr, status = ruby(EXE, "help", "check", env: {"RUBYOPT" => "w r#{preload}"})

    assert status.success?, stderr
    assert_includes stdout, "--format"
    assert_equal [["1.99.0", true].inspect, [@thor.version.to_s, true].inspect],
      File.readlines(File.join(@app, "dashless_versions"), chomp: true)
  end

  def test_rubyopt_keeps_literal_quotes_in_preload_paths
    preload = File.join(@app, "caller's_preload.rb")
    File.write(preload, 'File.open("preload_calls", "a") { |file| file.puts "loaded" }')

    stdout, stderr, status = ruby(EXE, "help", "check", env: {"RUBYOPT" => "-r#{preload}"})

    assert status.success?, stderr
    assert_includes stdout, "--format"
    assert_equal ["loaded", "loaded"], File.readlines(File.join(@app, "preload_calls"), chomp: true)
  end

  def test_replayed_preloads_see_the_original_program_and_arguments
    preload = File.join(@app, "context.rb")
    File.write(preload, 'File.open("contexts", "a") { |file| file.puts [$0, ARGV].inspect }')

    stdout, stderr, status = ruby(EXE, "help", "check", env: {"RUBYOPT" => "-r#{preload}"})

    assert status.success?, stderr
    assert_includes stdout, "--format"
    assert_equal [[EXE, ["help", "check"]].inspect] * 2,
      File.readlines(File.join(@app, "contexts"), chomp: true)
  end

  def test_terminal_bundle_setup_failure_is_a_user_error
    env = {"BUNDLE_FROZEN" => "1", "BUNDLE_PATH" => File.join(@app, "missing-gems")}
    output, status = ruby_in_terminal(EXE, "help", env: env)

    assert_equal 2, status.exitstatus, output
    assert_match(/Could not find.*thor/m, output)
    refute_match(/from .*:\d+|Traceback/, output)

    _stdout, stderr, status = ruby(EXE, "help", env: env)
    assert_equal 2, status.exitstatus, stderr
    assert_match(/Could not find.*thor/m, stderr)
    refute_match(/from .*:\d+|Traceback/, stderr)
  end

  def test_terminal_reexec_preserves_success_and_violation_exit_statuses
    output, status = ruby_in_terminal(EXE, "help", "check")

    assert_equal 0, status.exitstatus, output
    assert_includes output, "--format"

    File.write(File.join(@app, ".monkey_control.yml"), "preset: core\nbootstrap: rails\n")
    FileUtils.mkdir_p(File.join(@app, "config"))
    File.write(File.join(@app, "config/environment.rb"), <<~RUBY)
      class String
        def reexec_fixture_patch; end
      end
    RUBY
    output, status = ruby_in_terminal(EXE, "check", "--format", "json")

    assert_equal 1, status.exitstatus, output
    assert_includes output, "reexec_fixture_patch"
  end

  def ruby_in_terminal(*args, env: {})
    output = +""
    status = nil
    PTY.spawn(@env.merge(env), RbConfig.ruby, "-I", File.join(ROOT, "lib"),
      *args, chdir: @app) do |reader, writer, pid|
      writer.close
      begin
        loop { output << reader.readpartial(4096) }
      rescue EOFError, Errno::EIO
        # PTYs report EOF as EIO on Linux.
      end
      _, status = Process.wait2(pid)
    end
    [output, status]
  end

  def test_discovers_a_gemfile_in_a_parent_directory
    nested = File.join(@app, "nested")
    FileUtils.mkdir_p(nested)
    stdout, stderr, status = ruby("-e", <<~RUBY, EXE, "help", "check", chdir: nested)
      at_exit { puts "original process finished" }
      load ARGV.shift
    RUBY

    assert status.success?, stderr
    assert_includes stdout, "--format"
    refute_includes stdout, "original process finished"
  end

  def test_active_bundle_does_not_reexec
    stdout, stderr, status = ruby("-rbundler/setup", "-e", <<~RUBY, EXE)
      at_exit { puts "original process finished" }
      load ARGV.shift
    RUBY

    assert status.success?, stderr
    assert_includes stdout, "original process finished"
  end

  def test_without_a_gemfile_help_still_works
    # Any directory inside this checkout would discover the repository Gemfile.
    root = File.expand_path(File::SEPARATOR)
    refute File.exist?(File.join(root, "Gemfile"))
    refute File.exist?(File.join(root, "gems.rb"))
    stdout, stderr, status = ruby("-e", <<~RUBY, EXE, "help", "check", chdir: root)
      at_exit { puts "original process finished" }
      load ARGV.shift
    RUBY

    assert status.success?, stderr
    assert_includes stdout, "--format"
    assert_includes stdout, "original process finished"
  end

  def test_reexec_preserves_user_error_exit_status
    _stdout, stderr, status = ruby(EXE, "bogus")

    assert_equal 2, status.exitstatus, stderr
  end

  def test_missing_explicit_gemfile_is_a_user_error_not_a_help_success
    _stdout, stderr, status = ruby(EXE, "help", env: {"BUNDLE_GEMFILE" => File.join(@app, "missing")})

    assert_equal 2, status.exitstatus, stderr
    assert_includes stderr, "missing"
  end

  def test_an_unresolvable_bundle_does_not_fall_back_to_ambient_gems
    File.write(@gemfile, "\ngem 'monkey_control_missing_fixture', '= 0.0.0'\n", mode: "a")
    _stdout, stderr, status = ruby(EXE, "help")

    assert_equal 2, status.exitstatus, stderr
    assert_includes stderr, "monkey_control_missing_fixture"
  end

  def test_analysis_commands_never_auto_install_missing_dependencies
    File.write(@gemfile, "\ngem 'monkey_control_missing_fixture', '= 0.0.0'\n", mode: "a")

    %w[check init review].each do |command|
      stdout, stderr, status = ruby(EXE, command, env: {"BUNDLE_AUTO_INSTALL" => "true"})

      assert_equal 2, status.exitstatus, stderr
      assert_empty stdout
      assert_includes stderr, "bundle install"
      refute_includes stderr, "Automatically installing"
    end
  end

  def test_missing_desired_bundler_requires_an_explicit_install
    version = "#{Bundler.gem_version.segments.take(2).join(".")}.998"
    [{"BUNDLE_VERSION" => version}, {"BUNDLER_VERSION" => version}, {}].each do |selection|
      if selection.empty?
        lockfile = "#{@gemfile}.lock"
        File.write(lockfile, File.read(lockfile).sub(/BUNDLED WITH\n\s+\S+/, "BUNDLED WITH\n   #{version}"))
      end
      stdout, stderr, status = ruby(EXE, "help", "check",
        env: {"BUNDLE_AUTO_INSTALL" => "true"}.merge(selection))

      assert_equal 2, status.exitstatus, stderr
      assert_empty stdout
      assert_includes stderr, "Bundler #{version}"
      assert_includes stderr, "bundle install"
      refute_includes stderr, "Automatically installing"
    end
  end

  def test_reexec_preserves_interactive_io_and_uses_the_current_ruby
    File.write(File.join(@app, ".monkey_control.yml"), "preset: core\nbootstrap: rails\n")
    FileUtils.mkdir_p(File.join(@app, "config"))
    File.write(File.join(@app, "config/environment.rb"), <<~RUBY)
      puts "application boot output"
      class String
        def reexec_fixture_patch; end
      end
    RUBY
    bin = File.join(@app, "bin")
    FileUtils.mkdir_p(bin)
    %w[ruby bundle].each do |name|
      path = File.join(bin, name)
      File.write(path, "#!/bin/sh\nexit 99\n")
      File.chmod(0o755, path)
    end
    stdout, stderr, status = ruby(EXE, "review", "--gem", "application", "--class", "String",
      env: {"PATH" => "#{bin}#{File::PATH_SEPARATOR}#{ENV.fetch("PATH")}"}, input: "q\n")

    assert status.success?, stderr
    assert_includes stdout, "reexec_fixture_patch"
    assert_includes stdout, "[a]llow"
    assert_includes stderr, "application boot output"
    refute_includes stdout, "application boot output"
  end
end
