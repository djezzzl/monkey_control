# frozen_string_literal: true

require "bundler"
require "rbconfig"
require_relative "boot_output"

begin
  # Bundler's own restart can follow the script's shebang into a different Ruby.
  if ENV.fetch("BUNDLER_VERSION", "").empty?
    version = Bundler.settings[:version] || "lockfile"
    version = Bundler::LockfileParser.bundled_with if version == "lockfile"
    target = Gem::Version.new(version) if version && version != "system"
    if target && !target.to_s.end_with?(".dev") && target != Bundler.gem_version
      Bundler.configure
      if Bundler.rubygems.find_bundler(target.to_s)
        exec({"BUNDLER_VERSION" => target.to_s}, RbConfig.ruby,
          "-I", File.expand_path("..", __dir__), "-r", File.realpath(__FILE__),
          File.expand_path("../../exe/monkey_control", __dir__), *ARGV)
      end
    end
  end
  MonkeyControl::BootOutput.redirect_to($stderr) { require "bundler/setup" }
rescue Bundler::BundlerError, SystemCallError => e
  warn "Error: #{e.message}"
  exit 2
rescue SystemExit => e
  # With a terminal, bundler/setup prints its diagnostic and exits internally.
  raise if e.success?

  exit 2
end
