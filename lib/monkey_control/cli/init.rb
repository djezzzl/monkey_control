# frozen_string_literal: true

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
        Allowlist.validate_files!(Evaluation::ALLOWED_DIR)
        allowlist = Allowlist.load(Evaluation::ALLOWED_DIR)
        todolist = Todolist.load(Evaluation::TODO_FILE)
        result = Evaluation.new(app_root: Dir.pwd, diagnostics: @stderr, config: config,
          allowlist: allowlist, todolist: todolist).call
        observed = result.violations.uniq
        baseline = Presets.new.allowlist(preset: config.preset, ruby: RUBY_VERSION, rails: result.rails_version)
        accepted = observed.select do |patch|
          patch.severity != :warning &&
            (config.preset == "current" || baseline.allowed?(patch.class_name, patch.type, patch.name, patch.source_gem))
        end
        origin = StaleDecisions::CURATED_PRESETS.include?(config.preset) ? config.preset : "explicit"
        accepted.each do |patch|
          allowlist.add(gem: patch.source_gem, class_name: patch.class_name, type: patch.type,
            name: patch.name, source_location: patch.source_location, implementation: patch.implementation,
            origin: origin)
        end
        # Approved too, for evaluations without caller evidence (a snapshot
        # captured after boot).
        result.owner_mixins.each do |patch|
          identity = [patch.class_name, patch.type, patch.name, patch.source.key]
          next if todolist.present?(*identity) || allowlist.allowed?(*identity)
          next unless config.preset == "current" || baseline.allowed?(*identity)

          allowlist.add(gem: patch.source.key, class_name: patch.class_name, type: patch.type,
            name: patch.name, source_location: nil, origin: origin)
        end

        pruned = result.stale_decisions.prune if @options[:prune]
        result.stale_decisions.cleanup_presets

        # Nothing is written until boot, scan and preset loading all succeed.
        allowlist.save(Evaluation::ALLOWED_DIR, ruby_version: RUBY_VERSION, rails_version: result.rails_version)
        todolist.save(Evaluation::TODO_FILE) if pruned && pruned > 0
        File.write(Evaluation::CONFIG_FILE, <<~COMMENTS + data.to_yaml)
          # Explicit source approvals live in .monkey_control/allowed/<source>.yml.
          # init --force merges approvals and preserves todo debt and config settings.
          # Unknown files in allowed/ must be moved aside manually before initialization.
        COMMENTS
        @stdout.puts "#{accepted.length} allowed; #{observed.length - accepted.length} need review."
        report_remaining(observed - accepted)
        @stdout.puts "#{pruned} unused decision(s) pruned." if pruned
        CLI::EXIT_SUCCESS
      end

      private

      REMAINING_SOURCES_SHOWN = 5

      def report_remaining(remaining)
        return if remaining.empty?

        counts = remaining.map { |patch| patch.source_gem.to_s }.tally.sort_by { |source, count| [-count, source] }
        @stdout.puts "Need review by source:"
        counts.first(REMAINING_SOURCES_SHOWN).each { |source, count| @stdout.puts "  #{source}: #{count}" }
        hidden = counts.length - REMAINING_SOURCES_SHOWN
        @stdout.puts "  and #{hidden} more source(s)" if hidden > 0
        @stdout.puts "Next: run `monkey_control check` to list them, then `monkey_control review --gem SOURCE` to decide per source."
      end

      def configuration
        unless @options[:preset]
          raise ConfigError, <<~MESSAGE.chomp
            Choose an explicit preset: `monkey_control init --preset none|current|ruby|rails`.
              none: approve nothing; review every finding.
              current: trust everything observed now, not a curated judgment.
              ruby: free curated Ruby-library baseline shipped with this gem.
              rails: curated Ruby and Rails baseline shipped with this gem.
          MESSAGE
        end
        existing = File.exist?(Evaluation::CONFIG_FILE)
        if existing && !@options[:force]
          raise ConfigError, "#{Evaluation::CONFIG_FILE} already exists; use --force to merge explicit approvals and preserve todo."
        end
        # Validate before reading again so malformed config uses the usual error message.
        Config.load(Evaluation::CONFIG_FILE) if existing
        data = existing ? YAML.safe_load_file(Evaluation::CONFIG_FILE) || {} : {}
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
    end
  end
end
