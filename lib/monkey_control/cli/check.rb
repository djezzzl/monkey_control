# frozen_string_literal: true

require_relative "project"

module MonkeyControl
  class CLI
    class Check
      def initialize(options, stdout, stderr)
        @options = options
        @stdout = stdout
        @project = Project.new(stderr)
      end

      def run
        config = Config.load(@project.config_path)
        violations = @project.violations(config, allowlist: Allowlist.load(@project.allowed_dir),
          todolist: Todolist.load(@project.todo_path))

        format = @options[:format].to_sym
        Reporter.new(io: @stdout, format: format).report(violations)

        strict = @options.key?(:strict) ? @options[:strict] : config.strict
        strict_todo = config.strict_todo

        violations_only = violations.reject { |v| v.severity == :warning && !strict_todo }

        if violations_only.empty?
          CLI::EXIT_SUCCESS
        elsif strict
          CLI::EXIT_VIOLATIONS
        else
          CLI::EXIT_SUCCESS
        end
      end
    end
  end
end
