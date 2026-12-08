# frozen_string_literal: true

require "yaml"
require "fileutils"
require "time"

module MonkeyControl
  class Allowlist
    Entry = Data.define(:class_name, :type, :name, :source_location)

    def self.load(dir)
      list = new
      return list unless Dir.exist?(dir)

      Dir.glob(File.join(dir, "*.yml")).sort.each do |path|
        gem = File.basename(path, ".yml")
        begin
          data = YAML.safe_load_file(path, permitted_classes: [Symbol])
        rescue Psych::SyntaxError => e
          raise ConfigError, "Malformed allowlist file #{path}: #{e.message}"
        end

        entries = (data && data["entries"]) || []
        entries.each do |raw|
          list.add(
            gem: gem,
            class_name: raw.fetch("class"),
            type: raw.fetch("type").to_sym,
            name: coerce_name(raw.fetch("name"), raw.fetch("type").to_sym),
            source_location: raw["source_location"]
          )
        end
      end

      list
    end

    def self.coerce_name(value, type)
      return value if Violation::MIXIN_TYPES.include?(type)
      value.to_sym
    end

    def initialize
      @by_gem = Hash.new { |h, k| h[k] = [] }
    end

    def add(gem:, class_name:, type:, name:, source_location:)
      @by_gem[gem] << Entry.new(class_name: class_name, type: type, name: name, source_location: source_location)
    end

    def allow(patch)
      add(gem: patch.source_gem, class_name: patch.class_name, type: patch.type,
        name: patch.name, source_location: patch.source_location&.join(":"))
    end

    def allowed?(class_name, type, name, gem)
      entries = @by_gem[gem]
      return false if entries.empty?

      entries.any? { |e| e.class_name == class_name && e.type == type && e.name == name }
    end

    def entries_for(gem)
      @by_gem[gem].dup
    end

    def gems
      @by_gem.keys
    end

    def save(dir, ruby_version:, rails_version:, sources: gems)
      FileUtils.mkdir_p(dir)
      generated_at = Time.now.utc.iso8601

      sources.each do |gem|
        entries = @by_gem.fetch(gem)
        path = File.join(dir, "#{gem}.yml")
        tmp_path = "#{path}.tmp"

        body = {
          "version" => 1,
          "ruby" => ruby_version,
          "rails" => rails_version,
          "generated_at" => generated_at,
          "entries" => entries.map { |e| serialize_entry(e) }
        }

        File.write(tmp_path, body.to_yaml)
        File.rename(tmp_path, path)
      end
    end

    private

    def serialize_entry(entry)
      {
        "class" => entry.class_name,
        "type" => entry.type.to_s,
        "name" => Violation::MIXIN_TYPES.include?(entry.type) ? entry.name : entry.name.to_s,
        "source_location" => entry.source_location
      }
    end
  end
end
