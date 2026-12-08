# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"
require "rubygems/package"
require "rubygems/installer"

class MonkeyControl::BundleReexecTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  EXE = File.join(ROOT, "exe/monkey_control")

  def setup
    @app = Dir.mktmpdir("bundle-reexec-", __dir__)
    @env = MonkeyControl::PristineRuby::CLEAN_ENV.merge("BUNDLE_IGNORE_CONFIG" => "1")
    @gemfile = File.join(@app, "Gemfile")
    @thor = Gem.loaded_specs.fetch("thor") { Gem::Specification.find_by_name("thor") }
    File.write(@gemfile, <<~RUBY)
      gem "monkey_control", path: #{ROOT.dump}
      gem "thor", "= #{@thor.version}"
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
    build = File.join(@app, "build")
    FileUtils.mkdir_p(build)
    FileUtils.cp_r(File.join(@thor.full_gem_path, "lib"), build)
    spec = @thor.dup
    spec.version = "1.99.0"
    spec.executables = []
    spec.files = Dir.chdir(build) { Dir["lib/**/*"].select { |path| File.file?(path) } }
    package = File.join(build, "thor.gem")
    Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) do
      Dir.chdir(build) { Gem::Package.build(spec, true, false, package) }
      Gem::Installer.at(package, install_dir: File.join(@app, "gems"), ignore_dependencies: true).install
    end
    @env["GEM_PATH"] = ([File.join(@app, "gems")] + Gem.path).join(File::PATH_SEPARATOR)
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
