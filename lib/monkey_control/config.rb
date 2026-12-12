# frozen_string_literal: true

require "yaml"

module MonkeyControl
  class Config
    VALID_PRESETS = %w[none current ruby rails].freeze
    VALID_BOOTSTRAPS = %w[rails bundler].freeze

    attr_reader :preset, :bootstrap, :require_paths, :exclude_gems, :strict, :strict_todo,
      :track_changes, :strict_changes, :strict_stale

    def self.load(path)
      unless File.exist?(path)
        raise ConfigError, "No #{File.basename(path)} found at #{path} — run `monkey_control init` to create one."
      end

      data = begin
        YAML.safe_load_file(path) || {}
      rescue Psych::SyntaxError => e
        raise ConfigError, "Malformed #{File.basename(path)}: #{e.message}"
      end

      new(data)
    end

    def initialize(data)
      @preset = data["preset"] || "ruby"
      @bootstrap = data["bootstrap"] || "bundler"
      @require_paths = Array(data["require_paths"])
      watch = data["watch"] || {}
      @exclude_gems = Array(watch["exclude_gems"])
      @strict = data.fetch("strict", true)
      @strict_todo = data.fetch("strict_todo", false)
      @track_changes = data.fetch("track_changes", false)
      @strict_changes = data.fetch("strict_changes", false)
      @strict_stale = data.fetch("strict_stale", false)

      validate!
      freeze
    end

    private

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
