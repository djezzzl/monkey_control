# frozen_string_literal: true

require_relative "project"

module MonkeyControl
  class CLI
    class Init
      def initialize(options, stdout, stderr)
        @options = options
        @stdout = stdout
        @stderr = stderr
        @project = Project.new(stderr)
      end

      def run
        @project.with_writer_lock { seed }
      end

      private

      def seed
        if File.exist?(@project.config_path) && !@options[:force]
          raise ConfigError, ".monkey_control.yml already exists. Use --force to replace it."
        end
        existing = Dir.glob("*.yml", base: @project.allowed_dir)
        if existing.any? && !@options[:force]
          raise ConfigError, "Allowlists already exist in .monkey_control/allowed. Use --force to replace them."
        end

        rails_app = File.file?("config/environment.rb")
        settings = {
          "preset" => @options[:preset] || (rails_app ? "rails" : "core"),
          "bootstrap" => @options[:bootstrap] || (rails_app ? "rails" : "bundler"),
          "require_paths" => [], "watch" => {"exclude_gems" => []},
          "strict" => true, "strict_todo" => false
        }
        config = Config.new(settings)
        observed = @project.violations(config, allowlist: Allowlist.new, todolist: Todolist.new).uniq
        path = Presets.new.find(preset: config.preset, ruby: RUBY_VERSION, rails: @project.rails_version, stderr: @stderr)
        accepted = path ? intersection(observed, path) : observed
        allowed = Allowlist.new
        accepted.each { |patch| allowed.allow(patch) }

        allowed.save(@project.allowed_dir, ruby_version: RUBY_VERSION, rails_version: @project.rails_version)
        existing.each do |filename|
          File.delete(File.join(@project.allowed_dir, filename)) unless allowed.gems.include?(File.basename(filename, ".yml"))
        end
        File.write(@project.config_path, settings.to_yaml)
        @stdout.puts "Wrote .monkey_control.yml and #{allowed.gems.size} allowlists (#{accepted.size} patches)."
        @stdout.puts "#{observed.size - accepted.size} patches need review." if accepted.size < observed.size
        CLI::EXIT_SUCCESS
      end

      def intersection(observed, path)
        entries = YAML.safe_load_file(path).fetch("entries")
        keys = entries.map { |e| e.values_at("source_gem", "class", "type", "name") }.to_set
        observed.select do |p|
          p.source_gem != Source::UNKNOWN.key && keys.include?([p.source_gem, p.class_name, p.type.to_s, p.name.to_s])
        end
      end
    end
  end
end
