# frozen_string_literal: true

require "yaml"
require_relative "error"
require_relative "violation"

module MonkeyControl
  # Shared schema for approval, baseline, and todo files. Decisions from a
  # schema this version does not understand must never be honored.
  # @api private; see docs/api.md for the public API.
  module Schema
    VERSIONS = [nil, 1].freeze

    def self.with_file_errors(path, kind:)
      yield
    rescue Errno::EISDIR, Errno::EACCES, Errno::EPERM, Errno::ENOTDIR, Errno::ELOOP, Errno::ENOENT => e
      raise ConfigError, "Cannot read #{kind} input #{path}: #{e.message}. " \
        "Check that the path exists, is the expected file type, and has readable/searchable permissions."
    end

    def self.load_file(path, kind:, permitted_classes: [])
      with_file_errors(path, kind: kind) do
        unless File.stat(path).file?
          raise ConfigError, "Invalid #{kind} input #{path}: expected a regular file. Move it aside or replace it with a readable YAML file."
        end
        YAML.safe_load_file(path, permitted_classes: permitted_classes)
      end
    end

    def self.path_exists?(path, kind:)
      with_file_errors(path, kind: kind) do
        File.stat(path)
        true
      rescue Errno::ENOENT
        false
      end
    end

    def self.supported?(data)
      data.is_a?(Hash) && data["entries"].is_a?(Array) && VERSIONS.include?(data["version"])
    end

    # Stored locations are either absent or the [path, line] pair that
    # Method#source_location returns.
    def self.source_location?(value)
      value.nil? || (value.is_a?(Array) && value.length == 2 && value[0].is_a?(String) && value[1].is_a?(Integer))
    end

    def self.load_entries(path, kind:, required:, permitted_classes: [Symbol])
      load_document(path, kind: kind, required: required, permitted_classes: permitted_classes).fetch("entries")
    end

    # The whole validated file, for callers that also need its metadata.
    def self.load_document(path, kind:, required:, permitted_classes: [Symbol])
      data = begin
        load_file(path, kind: kind, permitted_classes: permitted_classes)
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
        unless source_location?(raw["source_location"])
          raise ConfigError, "Invalid source_location #{raw["source_location"].inspect} in #{kind} file #{path}: " \
            "entry #{index + 1}; expected null or [path, line]."
        end
        if kind == "allowlist" && raw.key?("origin") && !%w[explicit ruby rails].include?(raw["origin"])
          raise ConfigError, "Invalid approval origin #{raw["origin"].inspect} in #{path}: entry #{index + 1}."
        end
      end
      data
    end
  end
end
