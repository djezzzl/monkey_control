# frozen_string_literal: true

require "yaml"
require_relative "../error"

module MonkeyControl
  class BaselineGenerator
    module CoreLibraries
      def self.profile(ruby: RUBY_VERSION)
        minor = ruby.split(".").first(2).join(".")
        YAML.safe_load_file(File.join(__dir__, "core_libraries.yml")).fetch(minor) do
          raise ConfigError, "No stock core library profile for Ruby #{minor}; review and add one before generation"
        end
      end

      def self.gemfile
        profile.fetch("gems").map do |name, version|
          "gem #{name.dump}, #{version.dump}, require: false"
        end.join("\n")
      end
    end
  end
end
