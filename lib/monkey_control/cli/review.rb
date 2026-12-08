# frozen_string_literal: true

require_relative "project"

module MonkeyControl
  class CLI
    class Review
      def initialize(options, stdin, stdout, stderr)
        @options = options
        @stdin = stdin
        @stdout = stdout
        @project = Project.new(stderr)
      end

      def run
        if @options[:batch] && !(@options[:gem] || @options[:class])
          raise ConfigError, "--batch requires --gem or --class."
        end
        @project.with_writer_lock { review }
      end

      private

      def review
        config = Config.load(@project.config_path)
        allowed = Allowlist.load(@project.allowed_dir)
        todos = Todolist.load(@project.todo_path)
        patches = @project.violations(config, allowlist: allowed, todolist: todos).uniq.select do |p|
          (!@options[:gem] || @options[:gem] == p.source_gem) && (!@options[:class] || @options[:class] == p.class_name)
        end
        patches.sort_by! { |p| [p.source_gem, p.class_name, p.type, p.name.to_s] }
        if patches.empty?
          @stdout.puts "Nothing to review."
          return CLI::EXIT_SUCCESS
        end

        changed_sources = Set.new
        todos_changed = false
        counts = Hash.new(0)
        patches.each do |patch|
          action = @options[:batch] || prompt(patch)
          break if action == "quit"
          counts[action] += 1
          case action
          when "allow"
            allowed.allow(patch)
            changed_sources << patch.source_gem
            todos_changed = true if todos.remove(patch.class_name, patch.type, patch.name, patch.source_gem)
          when "todo"
            next if patch.severity == :warning
            todos.add(class_name: patch.class_name, type: patch.type, name: patch.name,
              source_gem: patch.source_gem, source_location: patch.source_location&.join(":"))
            todos_changed = true
          end
        end
        unless changed_sources.empty?
          allowed.save(@project.allowed_dir, ruby_version: RUBY_VERSION, rails_version: @project.rails_version, sources: changed_sources)
        end
        todos.save(@project.todo_path) if todos_changed
        @stdout.puts "Saved progress: #{counts["allow"]} allowed, #{counts["todo"]} todo, #{counts["skip"]} skipped."
        CLI::EXIT_SUCCESS
      end

      def prompt(patch)
        @stdout.puts "#{patch.class_name} (#{patch.type}) #{patch.name} — #{patch.source_gem} #{patch.source_location&.join(":")}"
        loop do
          @stdout.print "[a]llow / [t]odo / [s]kip / [q]uit / [?] help > "
          @stdout.flush
          case @stdin.gets&.strip&.downcase
          when "a", "allow" then return "allow"
          when "t", "todo" then return "todo"
          when "s", "skip" then return "skip"
          when nil, "q", "quit" then return "quit"
          when "?", "h", "help"
            @stdout.puts "Allow approves this patch; todo records a warning; skip leaves it unchanged; quit saves progress."
          else
            @stdout.puts "Unknown action. Type ? for help."
          end
        end
      end
    end
  end
end
