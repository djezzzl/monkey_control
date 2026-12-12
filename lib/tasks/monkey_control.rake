# frozen_string_literal: true

namespace :monkey_control do
  desc "Generate a clean baseline (OUTPUT=path, BOOTSTRAP=bundler|rails, CORE=true for stock libraries)"
  task :generate_baseline do
    require_relative "../monkey_control/baseline_generator"
    core = ENV.fetch("CORE", "false")
    unless %w[true false].include?(core)
      raise MonkeyControl::ConfigError, "CORE must be true or false"
    end
    MonkeyControl::BaselineGenerator.new.generate(
      output: ENV.fetch("OUTPUT"),
      bootstrap: ENV.fetch("BOOTSTRAP") { File.file?("config/environment.rb") ? "rails" : "bundler" },
      core: core == "true"
    )
  end
end
