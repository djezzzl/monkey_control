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

    def initialize(entries: [])
      @entries = entries.map { |entry| owned(entry) }
      @identities = {}
      @entries.each { |entry| @identities[identity(entry)] = true }
      @removed = {}
    end

    def entries
      compact!
      @entries.dup
    end

    def add(class_name:, type:, name:, source_gem:, source_location:, added_at: nil)
      return if present?(class_name, type, name, source_gem)

      entry = owned(Entry.new(
        class_name: class_name,
        type: type,
        name: name,
        source_gem: source_gem,
        source_location: source_location,
        added_at: added_at || Time.now.utc.iso8601
      ))
      key = identity(entry)
      # A pending removal of this identity must not drop the entry appended now.
      compact! if @removed.key?(key)
      @entries << entry
      @identities[key] = true
    end

    def present?(class_name, type, name, gem)
      @identities.key?([class_name, type, name, gem])
    end

    # Removal is recorded and applied in one pass on the next read or save, so
    # batch reviews do not rescan every entry per removed patch.
    def remove(class_name, type, name, gem)
      key = [own(class_name), type, own(name), own(gem)]
      @removed[key] = true if @identities.delete(key)
    end

    def save(path)
      FileUtils.mkdir_p(File.dirname(path))
      tmp = "#{path}.tmp"
      body = {
        "version" => 1,
        "entries" => entries.map { |e| serialize(e) }
      }
      File.write(tmp, body.to_yaml)
      File.rename(tmp, path)
    end

    private

    def compact!
      return if @removed.empty?

      removed = @removed
      @removed = {}
      @entries.reject! { |entry| removed.key?(identity(entry)) }
    end

    def identity(entry)
      [entry.class_name, entry.type, entry.name, entry.source_gem]
    end

    # Own frozen copies so later mutation cannot desynchronize the identity index.
    def owned(entry)
      entry.with(class_name: own(entry.class_name), name: own(entry.name), source_gem: own(entry.source_gem))
    end

    def own(value)
      value.is_a?(String) ? -value : value
    end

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
