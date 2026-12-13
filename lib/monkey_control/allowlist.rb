# frozen_string_literal: true

require "yaml"
require "fileutils"
require "time"
require_relative "schema"
require_relative "implementation"

module MonkeyControl
  # @api private; see docs/api.md for the public API.
  class Allowlist
    Entry = Data.define(:class_name, :type, :name, :source_location, :implementation, :origin) do
      def initialize(class_name:, type:, name:, source_location:, implementation: nil, origin: nil)
        super
      end
    end

    def self.validate_files!(dir)
      exists = Schema.path_exists?(dir, kind: "allowlist directory")
      if File.symlink?(dir) || (exists && !File.directory?(dir))
        raise ConfigError, "Unrecognized allowlist directory #{dir}. Move it aside before writing approvals."
      end
      return unless exists

      unexpected = Schema.with_file_errors(dir, kind: "allowlist directory") { Dir.children(dir) }.reject do |name|
        path = File.join(dir, name)
        stat = Schema.with_file_errors(path, kind: "allowlist") { File.lstat(path) }
        name.end_with?(".yml") && stat.file? && allowlist_file?(path)
      end
      return if unexpected.empty?

      raise ConfigError, "Unrecognized files in #{dir}: #{unexpected.sort.join(", ")}. Move them aside before writing approvals."
    end

    def self.allowlist_file?(path)
      Schema.supported?(Schema.load_file(path, kind: "allowlist", permitted_classes: [Symbol]))
    rescue Psych::Exception
      false
    end
    private_class_method :allowlist_file?

    def self.load(dir)
      list = new
      return list unless Schema.path_exists?(dir, kind: "allowlist directory")
      unless File.directory?(dir)
        raise ConfigError, "Invalid allowlist directory #{dir}: expected a directory. Move it aside or replace it with a readable directory."
      end

      names = Schema.with_file_errors(dir, kind: "allowlist directory") { Dir.children(dir) }
      names.select { |name| !name.start_with?(".") && name.end_with?(".yml") }.sort.each do |name|
        path = File.join(dir, name)
        gem = File.basename(path, ".yml")
        entries = Schema.load_entries(path, kind: "allowlist", required: %w[class type name])
        entries.each do |raw|
          Implementation.validate!(raw["implementation"], path) if raw.key?("implementation")
          list.add(
            gem: gem,
            class_name: raw.fetch("class"),
            type: raw.fetch("type").to_sym,
            name: coerce_name(raw.fetch("name"), raw.fetch("type").to_sym),
            source_location: raw["source_location"],
            implementation: raw["implementation"],
            origin: raw["origin"]
          )
        end
        list.remember_file(gem, Schema.load_file(path, kind: "allowlist", permitted_classes: [Symbol]))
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
      @file_metadata = {}
      @saved_entries = {}
    end

    def remember_file(gem, body)
      @file_metadata[gem] = body
      # Independent bytes capture nested mutations without warming YAML's IO helpers before scanning.
      @saved_entries[gem] = Marshal.dump(entries_for(gem).map { |entry| serialize_entry(entry) })
    end

    def runtime_compatible?(gem, ruby_version:, rails_version:)
      metadata = @file_metadata.fetch(gem, {})
      same_minor?(metadata["ruby"], ruby_version) && same_minor?(metadata["rails"], rails_version)
    end

    # Patch upgrades keep a file in scope; untouched files are not restamped,
    # so exact matching would silently disable stale warnings after one.
    private def same_minor?(recorded, current)
      return true if recorded.nil?
      return false if current.nil?

      recorded.to_s.split(".").first(2) == current.to_s.split(".").first(2)
    end

    def add(gem:, class_name:, type:, name:, source_location:, implementation: nil, origin: nil)
      # Own frozen copies so later mutation cannot desynchronize the identity index.
      class_name = -class_name if class_name.is_a?(String)
      name = -name if name.is_a?(String)
      entry = Entry.new(class_name: class_name, type: type, name: name, source_location: source_location,
        implementation: implementation, origin: origin)
      @by_gem[gem] << entry
      key = [class_name, type, name]
      previous = @identities_by_gem[gem][key]
      unless previous&.origin == "explicit" && origin != "explicit"
        @identities_by_gem[gem][key] = entry
      end
    end

    def mark_preset(entry, gem, preset)
      position = @by_gem[gem].index { |candidate| candidate.equal?(entry) }
      return unless position

      updated = entry.with(origin: preset)
      @by_gem[gem][position] = updated
      key = [entry.class_name, entry.type, entry.name]
      if @identities_by_gem[gem][key].equal?(entry)
        @identities_by_gem[gem][key] = updated
      end
    end

    def remove_entry(entry, gem)
      position = @by_gem[gem].index { |candidate| candidate.equal?(entry) }
      return unless position

      @by_gem[gem].delete_at(position)
      key = [entry.class_name, entry.type, entry.name]
      return unless @identities_by_gem[gem][key].equal?(entry)

      remaining = @by_gem[gem].select { |candidate| key == [candidate.class_name, candidate.type, candidate.name] }
      replacement = remaining.reverse.find { |candidate| candidate.origin == "explicit" } || remaining.last
      if replacement
        @identities_by_gem[gem][key] = replacement
      else
        @identities_by_gem[gem].delete(key)
      end
    end

    def entry_for(class_name, type, name, gem)
      @identities_by_gem[gem][[class_name, type, name]]
    end

    def remove(class_name, type, name, gem)
      return unless @identities_by_gem[gem].delete([class_name, type, name])

      @by_gem[gem].reject! { |entry| [entry.class_name, entry.type, entry.name] == [class_name, type, name] }
    end

    def replace(gem:, class_name:, type:, name:, source_location:, implementation: nil, origin: nil)
      entries = @by_gem[gem]
      position = if entry_for(class_name, type, name, gem)
        entries.index { |entry| [entry.class_name, entry.type, entry.name] == [class_name, type, name] }
      end
      remove(class_name, type, name, gem)
      add(gem: gem, class_name: class_name, type: type, name: name, source_location: source_location,
        implementation: implementation, origin: origin)
      entries.insert(position, entries.pop) if position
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
        serialized = entries.map { |e| serialize_entry(e) }
        next if File.file?(path) && @saved_entries[gem] == Marshal.dump(serialized)

        body = {
          "version" => 1,
          "ruby" => ruby_version,
          "rails" => rails_version,
          "generated_at" => generated_at,
          "entries" => serialized
        }
        next if unchanged?(path, body)

        File.write(tmp_path, body.to_yaml)
        File.rename(tmp_path, path)
        remember_file(gem, body)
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
      body = {
        "class" => entry.class_name,
        "type" => entry.type.to_s,
        "name" => Violation::MIXIN_TYPES.include?(entry.type) ? entry.name : entry.name.to_s,
        "source_location" => entry.source_location
      }
      if entry.implementation
        # source_location and implementation.location may be the same array;
        # emit plain YAML without anchors (safe_load deliberately rejects aliases).
        body["implementation"] = entry.implementation.transform_values { |value| value.is_a?(Array) ? value.dup : value }
      end
      body["origin"] = entry.origin if entry.origin
      body
    end
  end
end
