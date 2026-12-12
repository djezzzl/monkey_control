# frozen_string_literal: true

namespace :monkey_control do
  desc "Generate a clean baseline (OUTPUT=path, BOOTSTRAP=bundler|rails, STOCK_LIBRARIES=true for stock libraries)"
  task :generate_baseline do
    require_relative "../monkey_control/baseline_generator"
    stock_libraries = ENV.fetch("STOCK_LIBRARIES", "false")
    unless %w[true false].include?(stock_libraries)
      raise MonkeyControl::ConfigError, "STOCK_LIBRARIES must be true or false"
    end
    MonkeyControl::BaselineGenerator.new.generate(
      output: ENV.fetch("OUTPUT"),
      bootstrap: ENV.fetch("BOOTSTRAP") { File.file?("config/environment.rb") ? "rails" : "bundler" },
      stock_libraries: stock_libraries == "true"
    )
  end
end
