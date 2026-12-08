# frozen_string_literal: true

# Restore the caller's options before Bundler captures its original environment.
# Only this interpreter needs our preload; descendants get normal Bundler setup.
ENV["RUBYOPT"] = ENV.delete("MONKEY_CONTROL_ORIGINAL_RUBYOPT")

require "bundler"

begin
  require "bundler/setup"
rescue Bundler::BundlerError => e
  warn "Error: #{e.message}"
  exit 2
rescue SystemExit => e
  # With a terminal, bundler/setup prints its diagnostic and exits internally.
  raise if e.success?

  exit 2
end
