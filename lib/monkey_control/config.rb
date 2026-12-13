# frozen_string_literal: true

require "yaml"
require_relative "schema"

module MonkeyControl
  # @api private; see docs/api.md for the public API.
  class Config
    VALID_PRESETS = %w[none current ruby rails].freeze
    VALID_BOOTSTRAPS = %w[rails bundler].freeze

    attr_reader :preset, :bootstrap, :require_paths, :exclude_gems, :strict, :strict_todo,
      :track_changes, :strict_changes, :strict_stale

    def self.load(path)
      unless Schema.path_exists?(path, kind: "config")
        raise ConfigError, "No #{File.basename(path)} found at #{path} — run `monkey_control init --preset PRESET` " \
          "(PRESET is one of: #{VALID_PRESETS.join(", ")}) to create one."
      end

      data = begin
        Schema.load_file(path, kind: "config")
      rescue Psych::Exception => e
        raise ConfigError, "Malformed #{File.basename(path)}: #{e.message}"
      end

      # An empty file means defaults; `false` and other scalars are malformed.
      new(data.nil? ? {} : data)
    end

    def initialize(data)
      unless data.is_a?(Hash)
        raise ConfigError, "Malformed config: expected a mapping of settings, got #{data.inspect}"
      end
      unless data["watch"].nil? || data["watch"].is_a?(Hash)
        raise ConfigError, "Invalid watch #{data["watch"].inspect}. Must be a mapping (e.g. `exclude_gems: [...]`)"
      end

      @preset = data["preset"] || "ruby"
      @bootstrap = data["bootstrap"] || "bundler"
      @require_paths = string_list("require_paths", data["require_paths"])
      watch = data["watch"] || {}
      @exclude_gems = string_list("watch.exclude_gems", watch["exclude_gems"])
      @strict = data.fetch("strict", true)
      @strict_todo = data.fetch("strict_todo", false)
      @track_changes = data.fetch("track_changes", false)
      @strict_changes = data.fetch("strict_changes", false)
      @strict_stale = data.fetch("strict_stale", false)

      validate!
      freeze
    end

    private

    def string_list(key, value)
      list = Array(value)
      return list if (value.nil? || value.is_a?(String) || value.is_a?(Array)) && list.all?(String)

      raise ConfigError, "Invalid #{key} #{value.inspect}. Must be a string or a list of strings"
    end

    def validate!
      unless VALID_PRESETS.include?(@preset)
        raise ConfigError, "Invalid preset #{@preset.inspect}. Must be one of: #{VALID_PRESETS.join(", ")}"
      end
      unless VALID_BOOTSTRAPS.include?(@bootstrap)
        raise ConfigError, "Invalid bootstrap #{@bootstrap.inspect}. Must be one of: #{VALID_BOOTSTRAPS.join(", ")}"
      end
      # A blank `strict:` must not silently switch the CI gate off.
      {"strict" => @strict, "strict_todo" => @strict_todo,
       "track_changes" => @track_changes, "strict_changes" => @strict_changes,
       "strict_stale" => @strict_stale}.each do |key, value|
        raise ConfigError, "Invalid #{key} #{value.inspect}. Must be true or false" unless value == true || value == false
      end
    end
  end
end
