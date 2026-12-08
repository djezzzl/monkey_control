# frozen_string_literal: true

namespace :monkey_control do
  desc "Generate a clean Ruby or Rails baseline (OUTPUT=path, BOOTSTRAP=bundler|rails)"
  task :generate_baseline do
    require_relative "../monkey_control/baseline_generator"
    MonkeyControl::BaselineGenerator.new.generate(
      output: ENV.fetch("OUTPUT"),
      bootstrap: ENV.fetch("BOOTSTRAP") { File.file?("config/environment.rb") ? "rails" : "bundler" }
    )
  end
end
