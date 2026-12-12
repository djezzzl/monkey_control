# frozen_string_literal: true

require_relative "scan"

module MonkeyControl
  class CLI
    class Review
      def initialize(options, stdin, stdout, stderr)
        @options = options
        @stdin = stdin
        @stdout = stdout
        @stderr = stderr
      end

      def run
        validate_batch!
        config = Config.load(Scan::CONFIG_FILE)
        if @options[:refresh_fingerprints] && !config.track_changes
          raise ConfigError, "--refresh-fingerprints requires track_changes: true."
        end
        Allowlist.validate_files!(Scan::ALLOWED_DIR)
        allowlist = Allowlist.load(Scan::ALLOWED_DIR)
        todolist = Todolist.load(Scan::TODO_FILE)
        scan = Scan.new(config, @stderr)
        patches = scan.call(allowlist: allowlist, todolist: todolist,
          refresh_fingerprints: @options[:refresh_fingerprints]).uniq.select do |patch|
          (!filter?(:gem) || patch.source_gem == @options[:gem]) &&
            (!filter?(:class) || patch.class_name == @options[:class])
        end
        patches.sort_by! { |patch| [patch.class_name, patch.type.to_s, patch.name.to_s, patch.source_gem] }
        pruned = scan.stale_decisions.prune(gem: @options[:gem], class_name: @options[:class]) if @options[:prune]
        scan.stale_decisions.cleanup_presets(gem: @options[:gem], class_name: @options[:class])
        patches.each do |patch|
          action = @options[:batch] || prompt(patch)
          break if action == "quit"

          attributes = {class_name: patch.class_name, type: patch.type, name: patch.name,
                        source_location: patch.source_location}
          case action
          when "allow"
            previous = allowlist.entry_for(patch.class_name, patch.type, patch.name, patch.source_gem)
            allowlist.replace(**attributes, gem: patch.source_gem, implementation: patch.implementation,
              origin: previous ? previous.origin : "explicit")
            todolist.remove(patch.class_name, patch.type, patch.name, patch.source_gem)
          when "todo"
            allowlist.remove(patch.class_name, patch.type, patch.name, patch.source_gem)
            todolist.add(**attributes, source_gem: patch.source_gem)
          end
        end
        allowlist.save(Scan::ALLOWED_DIR, ruby_version: RUBY_VERSION, rails_version: scan.rails_version)
        todolist.save(Scan::TODO_FILE)
        @stdout.puts "Review progress saved."
        @stdout.puts "#{pruned} unused decision(s) pruned." if pruned
        CLI::EXIT_SUCCESS
      end

      private

      def filter?(name)
        !@options[name].to_s.strip.empty?
      end

      def validate_batch!
        return unless @options[:batch]

        unless %w[allow todo].include?(@options[:batch])
          raise ConfigError, "--batch must be allow or todo."
        end
        unless @options[:all] || filter?(:gem) || filter?(:class)
          raise ConfigError, "--batch requires --gem or --class, or explicit --all for an unfiltered batch."
        end
      end

      def prompt(patch)
        @stdout.puts "#{patch.class_name} #{patch.type} #{patch.name} (#{patch.source_gem}, #{patch.severity})"
        @stdout.puts "  #{patch.source_location.join(":")}" if patch.source_location
        if patch.status != :unapproved
          @stdout.puts "  #{patch.status}"
          @stdout.puts "  previous: #{Implementation.describe(patch.previous_implementation)}"
          @stdout.puts "  current: #{Implementation.describe(patch.implementation)}"
        elsif patch.implementation
          @stdout.puts "  current: #{Implementation.describe(patch.implementation)}"
        end
        loop do
          @stdout.print "[a]llow, [t]odo, [s]kip, [q]uit, [?]help: "
          @stdout.flush
          input = @stdin.gets
          return "quit" if input.nil?

          case input.strip.downcase
          when "a" then return "allow"
          when "t" then return "todo"
          when "s" then return "skip"
          when "q" then return "quit"
          when "?"
            @stdout.puts "allow approves this patch/current implementation; todo revokes any approval and records debt (a check warning); skip leaves the decision unchanged; quit saves progress."
          else
            @stdout.puts "Invalid action. Enter a, t, s, q, or ?."
          end
        end
      end
    end
  end
end
