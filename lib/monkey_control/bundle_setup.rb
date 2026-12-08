# frozen_string_literal: true

require "bundler"
require_relative "boot_output"

begin
  # A Bundler version switch execs and cannot restore a redirected descriptor.
  Bundler.auto_switch
  MonkeyControl::BootOutput.redirect_to($stderr) { require "bundler/setup" }
rescue Bundler::BundlerError => e
  warn "Error: #{e.message}"
  exit 2
rescue SystemExit => e
  # With a terminal, bundler/setup prints its diagnostic and exits internally.
  raise if e.success?

  exit 2
end
