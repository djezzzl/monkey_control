# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "error"

module MonkeyControl
  # Never scan the Rake process: it may already contain tests or application code.
  class BaselineGenerator
    WORKER = File.expand_path("baseline_generator/worker.rb", __dir__)

    def generate(output:, bootstrap:, stock_libraries: false)
      unless %w[bundler rails].include?(bootstrap)
        raise ConfigError, "Invalid baseline bootstrap #{bootstrap.inspect}"
      end
      if stock_libraries && bootstrap != "bundler"
        raise ConfigError, "Stock library generation requires BOOTSTRAP=bundler"
      end

      require_relative "pristine_ruby"
      env = PristineRuby::CLEAN_ENV.merge("BUNDLE_GEMFILE" => File.expand_path(ENV.fetch("BUNDLE_GEMFILE", "Gemfile")))
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, WORKER, File.expand_path(output), bootstrap, stock_libraries.to_s)
      raise Error, "Baseline generation failed: #{stderr}" unless status.success?
    end
  end
end
