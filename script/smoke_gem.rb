# frozen_string_literal: true

require "tmpdir"
require "open3"
require "rubygems/package"
require "fileutils"
require_relative "../lib/monkey_control/version"

package = File.expand_path(ARGV.fetch(0))
spec = Gem::Package.new(package).spec
unless spec.name == "monkey_control" && spec.version.to_s == MonkeyControl::VERSION &&
    spec.license == "MIT" && spec.required_ruby_version.to_s == ">= 3.3.0" &&
    spec.metadata["rubygems_mfa_required"] == "true"
  abort "Packaged gem identity, source version, license, Ruby requirement or MFA metadata mismatch"
end
required = %w[LICENSE.txt CHANGELOG.md exe/monkey_control lib/tasks/monkey_control.rake sig/monkey_control.rbs] +
  Dir["lib/**/*.{rb,yml}"]
missing = required - spec.files
forbidden = spec.files.grep(%r{\A(?:test/|script/|docs/|provenance/|bin/|\.github/|README\.md|AGENTS\.md|Gemfile|Rakefile)})
abort "Invalid gem manifest: missing #{missing.inspect}; forbidden #{forbidden.inspect}" unless missing.empty? && forbidden.empty?

Dir.mktmpdir("monkey-control-smoke-") do |dir|
  home = File.join(dir, "gems")
  app = File.join(dir, "app")
  FileUtils.mkdir_p(app)
  env = ENV.keys.grep(/\ABUNDLE_/).to_h { |key| [key, nil] }
    .merge("GEM_HOME" => home, "GEM_PATH" => home, "RUBYOPT" => nil, "RUBYLIB" => nil)
  run = lambda do |*args|
    stdout, stderr, status = Open3.capture3(env, Gem.ruby, *args, chdir: app)
    abort "#{args.inspect} failed:\n#{stdout}#{stderr}" unless status.success?
    puts stdout
    stdout
  end
  run.call("-S", "gem", "install", "--no-document", package)
  # A real Bundler app must supply its boot prerequisites, not borrow dev gems.
  run.call("-S", "gem", "install", "--no-document", "rake")
  exe = File.join(home, "bin", "monkey_control")
  abort "Installed version differs from package" unless run.call(exe, "--version").strip == spec.version.to_s
  run.call(exe, "help")
  run.call(exe, "init", "--help")
  File.write(File.join(app, "Gemfile"), <<~GEMFILE)
    source "https://rubygems.org"
    gem "monkey_control", "#{spec.version}"
    gem "rake"
  GEMFILE
  run.call("-S", "bundle", "lock", "--local")
  run.call(exe, "init", "--preset", "current")
  before = Dir.glob("**/*", File::FNM_DOTMATCH, base: app).select { |path| File.file?(File.join(app, path)) }
    .to_h { |path| [path, File.binread(File.join(app, path))] }
  run.call(exe, "check")
  after = Dir.glob("**/*", File::FNM_DOTMATCH, base: app).select { |path| File.file?(File.join(app, path)) }
    .to_h { |path| [path, File.binread(File.join(app, path))] }
  abort "check modified the application" unless before == after
end
puts "Packaged gem manifest, installation, help, init and read-only check passed."
