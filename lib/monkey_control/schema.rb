# frozen_string_literal: true

require "yaml"
require_relative "error"
require_relative "violation"

module MonkeyControl
  # Shared schema for approval, baseline, and todo files. Decisions from a
  # schema this version does not understand must never be honored.
  module Schema
    VERSIONS = [nil, 1].freeze

    def self.supported?(data)
      data.is_a?(Hash) && data["entries"].is_a?(Array) && VERSIONS.include?(data["version"])
    end

    def self.load_entries(path, kind:, required:, permitted_classes: [Symbol])
      data = begin
        YAML.safe_load_file(path, permitted_classes: permitted_classes)
      rescue Psych::Exception => e
        raise ConfigError, "Malformed #{kind} file #{path}: #{e.message}"
      end

      unless supported?(data)
        raise ConfigError, "Unrecognized #{kind} schema in #{path}; expected version 1 with an entries array."
      end

      entries = data["entries"]
      entries.each_with_index do |raw, index|
        valid_entry = raw.is_a?(Hash) && required.all? { |key| raw[key].is_a?(String) || raw[key].is_a?(Symbol) }
        unless valid_entry
          raise ConfigError, "Malformed #{kind} file #{path}: entry #{index + 1} must be a mapping with #{required.join(", ")}."
        end
        unless Violation::VALID_TYPES.include?(raw.fetch("type").to_sym)
          raise ConfigError, "Invalid patch type #{raw["type"].inspect} in #{kind} file #{path}: entry #{index + 1}."
        end
        if kind == "allowlist" && raw.key?("origin") && !%w[explicit core rails].include?(raw["origin"])
          raise ConfigError, "Invalid approval origin #{raw["origin"].inspect} in #{path}: entry #{index + 1}."
        end
      end
      entries
    end
  end
end
