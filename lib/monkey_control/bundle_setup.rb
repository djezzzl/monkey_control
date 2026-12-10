# frozen_string_literal: true

require "bundler"
require "rbconfig"
require_relative "boot_output"

begin
  # Bundler's own restart can follow the script's shebang into a different Ruby.
  version = ENV["BUNDLER_VERSION"]
  version = Bundler.settings[:version] if !version || version.empty?
  version = "lockfile" if !version || version.empty?
  version = Bundler::LockfileParser.bundled_with if version == "lockfile"
  target = Gem::Version.new(version) if version && version != "system"
  if target && target != Bundler.gem_version
    Bundler.configure
    unless Bundler.rubygems.find_bundler(target.to_s)
      raise Bundler::GemNotFound, "Bundler #{target} is not installed."
    end
    exec({"BUNDLER_VERSION" => target.to_s}, RbConfig.ruby,
      "-I", File.expand_path("..", __dir__), "-r", File.realpath(__FILE__),
      File.expand_path("../../exe/monkey_control", __dir__), *ARGV)
  end
  MonkeyControl::BootOutput.redirect_to($stderr) do
    Bundler.settings.temporary(auto_install: false) { require "bundler/setup" }
  end
rescue Bundler::BundlerError, SystemCallError => e
  warn "Error: #{e.message}"
  warn "Run `bundle install` first." if e.is_a?(Bundler::BundlerError)
  exit 2
rescue SystemExit => e
  # With a terminal, bundler/setup prints its diagnostic and exits internally.
  raise if e.success?

  warn "Run `bundle install` first."
  exit 2
end
