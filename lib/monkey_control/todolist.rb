# frozen_string_literal: true

require "yaml"
require "fileutils"
require "time"

module MonkeyControl
  class Todolist
    Entry = Data.define(:class_name, :type, :name, :source_gem, :source_location, :added_at)

    def self.load(path)
      return new(entries: []) unless File.exist?(path)

      data = begin
        YAML.safe_load_file(path, permitted_classes: [Symbol, Time])
      rescue Psych::SyntaxError => e
        raise ConfigError, "Malformed todo file #{path}: #{e.message}"
      end

      unless data.is_a?(Hash) && data["entries"].is_a?(Array) && [nil, 1].include?(data["version"])
        raise ConfigError, "Unrecognized todo schema in #{path}; expected version 1 with an entries array."
      end

      raw_entries = data["entries"]
      entries = raw_entries.map do |raw|
        type = raw.fetch("type").to_sym
        Entry.new(
          class_name: raw.fetch("class"),
          type: type,
          name: Violation::MIXIN_TYPES.include?(type) ? raw.fetch("name") : raw.fetch("name").to_sym,
          source_gem: raw.fetch("source_gem"),
          source_location: raw["source_location"],
          added_at: raw["added_at"]
        )
      end

      new(entries: entries)
    end

    attr_reader :entries

    def initialize(entries: [])
      @entries = entries
    end

    def add(class_name:, type:, name:, source_gem:, source_location:, added_at: nil)
      return if present?(class_name, type, name, source_gem)

      @entries << Entry.new(
        class_name: class_name,
        type: type,
        name: name,
        source_gem: source_gem,
        source_location: source_location,
        added_at: added_at || Time.now.utc.iso8601
      )
    end

    def present?(class_name, type, name, gem)
      @entries.any? do |e|
        e.class_name == class_name && e.type == type && e.name == name && e.source_gem == gem
      end
    end

    def remove(class_name, type, name, gem)
      @entries.reject! do |e|
        e.class_name == class_name && e.type == type && e.name == name && e.source_gem == gem
      end
    end

    def save(path)
      FileUtils.mkdir_p(File.dirname(path))
      tmp = "#{path}.tmp"
      body = {
        "version" => 1,
        "entries" => @entries.map { |e| serialize(e) }
      }
      File.write(tmp, body.to_yaml)
      File.rename(tmp, path)
    end

    private

    def serialize(entry)
      {
        "class" => entry.class_name,
        "type" => entry.type.to_s,
        "name" => Violation::MIXIN_TYPES.include?(entry.type) ? entry.name : entry.name.to_s,
        "source_gem" => entry.source_gem,
        "source_location" => entry.source_location,
        "added_at" => entry.added_at
      }
    end
  end
end
