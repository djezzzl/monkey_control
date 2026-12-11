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
        violations = Scan.new(config, @stderr).call(allowlist: allowlist, todolist: todolist)

        format = @options[:format].to_sym
        Reporter.new(io: @stdout, format: format).report(violations)

        strict = @options.key?(:strict) ? @options[:strict] : config.strict
        RuntimeEvaluation.exit_status(violations, strict: strict, strict_todo: config.strict_todo)
      end
    end
  end
end
