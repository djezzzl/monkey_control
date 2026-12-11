# frozen_string_literal: true

require "yaml"
require "fileutils"
require "time"

module MonkeyControl
  class Allowlist
    Entry = Data.define(:class_name, :type, :name, :source_location)

    def self.validate_files!(dir)
      if File.symlink?(dir) || (File.exist?(dir) && !File.directory?(dir))
        raise ConfigError, "Unrecognized allowlist directory #{dir}. Move it aside before writing approvals."
      end
      return unless Dir.exist?(dir)

      unexpected = Dir.children(dir).reject do |name|
        path = File.join(dir, name)
        name.end_with?(".yml") && File.file?(path) && !File.symlink?(path) && allowlist_file?(path)
      end
      return if unexpected.empty?

      raise ConfigError, "Unrecognized files in #{dir}: #{unexpected.sort.join(", ")}. Move them aside before writing approvals."
    end

    def self.allowlist_file?(path)
      data = YAML.safe_load_file(path, permitted_classes: [Symbol])
      data.is_a?(Hash) && data["entries"].is_a?(Array) && [nil, 1].include?(data["version"])
    rescue Psych::Exception
      false
    end
    private_class_method :allowlist_file?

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
      @identities_by_gem = Hash.new { |h, k| h[k] = {} }
    end

    def add(gem:, class_name:, type:, name:, source_location:)
      # Own frozen copies so later mutation cannot desynchronize the identity index.
      class_name = -class_name if class_name.is_a?(String)
      name = -name if name.is_a?(String)
      @by_gem[gem] << Entry.new(class_name: class_name, type: type, name: name, source_location: source_location)
      @identities_by_gem[gem][[class_name, type, name]] = true
    end

    def allowed?(class_name, type, name, gem)
      entries = @by_gem[gem]
      return false if entries.empty?

      @identities_by_gem[gem].key?([class_name, type, name])
    end

    def entries_for(gem)
      @by_gem[gem].dup
    end

    def gems
      @by_gem.keys
    end

    def save(dir, ruby_version:, rails_version:)
      FileUtils.mkdir_p(dir)
      generated_at = Time.now.utc.iso8601

      @by_gem.each do |gem, entries|
        path = File.join(dir, "#{gem}.yml")
        tmp_path = "#{path}.tmp"

        body = {
          "version" => 1,
          "ruby" => ruby_version,
          "rails" => rails_version,
          "generated_at" => generated_at,
          "entries" => entries.map { |e| serialize_entry(e) }
        }
        next if unchanged?(path, body)

        File.write(tmp_path, body.to_yaml)
        File.rename(tmp_path, path)
      end
    end

    private

    def unchanged?(path, body)
      return false unless File.file?(path)

      existing = YAML.safe_load_file(path, permitted_classes: [Symbol])
      existing.is_a?(Hash) && existing.except("generated_at") == body.except("generated_at")
    rescue Psych::SyntaxError => e
      raise ConfigError, "Malformed allowlist file #{path}: #{e.message}"
    end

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
