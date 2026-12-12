# frozen_string_literal: true

require_relative "scan"

module MonkeyControl
  class CLI
    class Check
      CONFIG_FILE = Scan::CONFIG_FILE
      ALLOWED_DIR = Scan::ALLOWED_DIR
      TODO_FILE = Scan::TODO_FILE

      def initialize(options, stdout, stderr)
        @options = options
        @stdout = stdout
        @stderr = stderr
      end

      def run
        config = Config.load(File.join(Dir.pwd, CONFIG_FILE))
        allowlist = Allowlist.load(File.join(Dir.pwd, ALLOWED_DIR))
        todolist = Todolist.load(File.join(Dir.pwd, TODO_FILE))
        scan = Scan.new(config, @stderr)
        violations = scan.call(allowlist: allowlist, todolist: todolist) + scan.stale_decisions.warnings

        format = @options[:format].to_sym
        Reporter.new(io: @stdout, format: format).report(violations)

        strict = @options.key?(:strict) ? @options[:strict] : config.strict
        violations_only = violations.select do |v|
          if %i[stale_approval stale_todo].include?(v.status)
            config.strict_stale
          elsif v.status == :changed
            config.strict_changes
          else
            v.severity != :warning || config.strict_todo
          end
        end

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
