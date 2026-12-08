# frozen_string_literal: true

require_relative "scan"

module MonkeyControl
  class CLI
    class Init
      def initialize(options, stdout, stderr)
        @options = options
        @stdout = stdout
        @stderr = stderr
      end

      def run
        data = configuration
        config = Config.new(data)
        validate_allowed_files!
        allowlist = Allowlist.load(Scan::ALLOWED_DIR)
        todolist = Todolist.load(Scan::TODO_FILE)
        scan = Scan.new(config, @stderr)
        observed = scan.call(allowlist: allowlist, todolist: todolist)
        baseline = baseline_allowlist(config.preset, scan.rails_version)
        accepted = observed.select do |patch|
          patch.severity != :warning &&
            (config.preset == "current" || baseline.allowed?(patch.class_name, patch.type, patch.name, patch.source_gem))
        end
        accepted.each do |patch|
          allowlist.add(gem: patch.source_gem, class_name: patch.class_name, type: patch.type,
            name: patch.name, source_location: patch.source_location)
        end

        # Nothing is written until boot, scan and preset loading all succeed.
        allowlist.save(Scan::ALLOWED_DIR, ruby_version: RUBY_VERSION, rails_version: scan.rails_version)
        File.write(Scan::CONFIG_FILE, <<~COMMENTS + data.to_yaml)
          # Explicit source approvals live in .monkey_control/allowed/<source>.yml.
          # init --force merges approvals and preserves todo debt and config settings.
          # Unknown files in allowed/ must be moved aside manually before initialization.
        COMMENTS
        @stdout.puts "#{accepted.length} allowed; #{observed.length - accepted.length} need review."
        CLI::EXIT_SUCCESS
      end

      private

      def configuration
        existing = File.exist?(Scan::CONFIG_FILE)
        if existing && !@options[:force]
          raise ConfigError, "#{Scan::CONFIG_FILE} already exists; use --force to merge explicit approvals and preserve todo."
        end
        # Validate before reading again so malformed config uses the usual error message.
        Config.load(Scan::CONFIG_FILE) if existing
        data = existing ? YAML.safe_load_file(Scan::CONFIG_FILE) || {} : {}
        rails_app = File.file?("config/environment.rb")
        data["preset"] = @options[:preset] || data["preset"] || (rails_app ? "rails" : "current")
        data["bootstrap"] = @options[:bootstrap] || data["bootstrap"] || (rails_app ? "rails" : "bundler")
        data["watch"] ||= {"exclude_gems" => []}
        data["strict"] = true unless data.key?("strict")
        data["strict_todo"] = false unless data.key?("strict_todo")
        data
      end

      def validate_allowed_files!
        return unless Dir.exist?(Scan::ALLOWED_DIR)

        unexpected = Dir.children(Scan::ALLOWED_DIR).reject do |name|
          path = File.join(Scan::ALLOWED_DIR, name)
          name.end_with?(".yml") && File.file?(path) && !File.symlink?(path) && allowlist_file?(path)
        end
        return if unexpected.empty?

        raise ConfigError, "Unrecognized files in #{Scan::ALLOWED_DIR}: #{unexpected.sort.join(", ")}. Move them aside before init."
      end

      def allowlist_file?(path)
        data = YAML.safe_load_file(path, permitted_classes: [Symbol])
        data.is_a?(Hash) && data["entries"].is_a?(Array)
      rescue Psych::Exception
        false
      end

      def baseline_allowlist(preset, rails_version)
        path = Presets.new.find(preset: preset, ruby: RUBY_VERSION, rails: rails_version)
        list = Allowlist.new
        return list unless path

        data = YAML.safe_load_file(path, permitted_classes: [Symbol])
        (data && data["entries"] || []).each do |raw|
          type = raw.fetch("type").to_sym
          list.add(gem: raw.fetch("source_gem"), class_name: raw.fetch("class"), type: type,
            name: Allowlist.coerce_name(raw.fetch("name"), type), source_location: raw["source_location"])
        end
        list
      rescue Psych::SyntaxError, KeyError => e
        raise ConfigError, "Malformed baseline #{path}: #{e.message}"
      end
    end
  end
end
