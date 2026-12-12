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
        Allowlist.validate_files!(Scan::ALLOWED_DIR)
        allowlist = Allowlist.load(Scan::ALLOWED_DIR)
        todolist = Todolist.load(Scan::TODO_FILE)
        scan = Scan.new(config, @stderr)
        observed = scan.call(allowlist: allowlist, todolist: todolist).uniq
        baseline = baseline_allowlist(config.preset, scan.rails_version)
        accepted = observed.select do |patch|
          patch.severity != :warning &&
            (config.preset == "current" || baseline.allowed?(patch.class_name, patch.type, patch.name, patch.source_gem))
        end
        accepted.each do |patch|
          allowlist.add(gem: patch.source_gem, class_name: patch.class_name, type: patch.type,
            name: patch.name, source_location: patch.source_location, implementation: patch.implementation)
        end

        pruned = scan.stale_decisions.prune if @options[:prune]

        # Nothing is written until boot, scan and preset loading all succeed.
        allowlist.save(Scan::ALLOWED_DIR, ruby_version: RUBY_VERSION, rails_version: scan.rails_version)
        todolist.save(Scan::TODO_FILE) if pruned && pruned > 0
        File.write(Scan::CONFIG_FILE, <<~COMMENTS + data.to_yaml)
          # Explicit source approvals live in .monkey_control/allowed/<source>.yml.
          # init --force merges approvals and preserves todo debt and config settings.
          # Unknown files in allowed/ must be moved aside manually before initialization.
        COMMENTS
        @stdout.puts "#{accepted.length} allowed; #{observed.length - accepted.length} need review."
        @stdout.puts "#{pruned} unused decision(s) pruned." if pruned
        CLI::EXIT_SUCCESS
      end

      private

      def configuration
        unless @options[:preset]
          raise ConfigError, <<~MESSAGE.chomp
            Choose an explicit preset: `monkey_control init --preset none|current|core|rails`.
              none: approve nothing; review every finding.
              current: trust everything observed now, not a curated judgment.
              core: free curated Ruby-library baseline shipped with this gem.
              rails: curated Rails baseline from MonkeyControl Pro (paid).
          MESSAGE
        end
        existing = File.exist?(Scan::CONFIG_FILE)
        if existing && !@options[:force]
          raise ConfigError, "#{Scan::CONFIG_FILE} already exists; use --force to merge explicit approvals and preserve todo."
        end
        # Validate before reading again so malformed config uses the usual error message.
        Config.load(Scan::CONFIG_FILE) if existing
        data = existing ? YAML.safe_load_file(Scan::CONFIG_FILE) || {} : {}
        rails_app = File.file?("config/environment.rb")
        data["preset"] = @options[:preset]
        data["bootstrap"] = @options[:bootstrap] || data["bootstrap"] || (rails_app ? "rails" : "bundler")
        data["watch"] ||= {"exclude_gems" => []}
        data["strict"] = true unless data.key?("strict")
        data["strict_todo"] = false unless data.key?("strict_todo")
        data["track_changes"] = false unless data.key?("track_changes")
        data["strict_changes"] = false unless data.key?("strict_changes")
        data["strict_stale"] = false unless data.key?("strict_stale")
        data
      end

      def baseline_allowlist(preset, rails_version)
        path = Presets.new.find(preset: preset, ruby: RUBY_VERSION, rails: rails_version)
        list = Allowlist.new
        return list unless path

        Schema.load_entries(path, kind: "baseline", required: %w[class type name source_gem]).each do |raw|
          type = raw.fetch("type").to_sym
          list.add(gem: raw.fetch("source_gem"), class_name: raw.fetch("class"), type: type,
            name: Allowlist.coerce_name(raw.fetch("name"), type), source_location: raw["source_location"])
        end
        list
      end
    end
  end
end
