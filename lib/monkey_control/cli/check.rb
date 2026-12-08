# frozen_string_literal: true

require_relative "../config"
require_relative "../bootstrap"
require_relative "../scanner"
require_relative "../pristine_ruby"
require_relative "../source_attribution"
require_relative "../provenance"
require_relative "../allowlist"
require_relative "../todolist"
require_relative "../policy"
require_relative "../reporter"

module MonkeyControl
  class CLI
    class Check
      CONFIG_FILE = ".monkey_control.yml"
      ALLOWED_DIR = ".monkey_control/allowed"
      TODO_FILE = ".monkey_control/todo.yml"

      def initialize(options, stdout, stderr)
        @options = options
        @stdout = stdout
        @stderr = stderr
      end

      def run
        config = Config.load(File.join(Dir.pwd, CONFIG_FILE))
        keeping_stdout_for_the_report { Bootstrap.create_for(config, app_root: Dir.pwd).load! }

        snapshot = Scanner.new.call
        provenance = Provenance.new(
          snapshot: snapshot,
          pristine: PristineRuby.capture,
          attribution: SourceAttribution.from_bundler(app_root: Dir.pwd)
        )
        allowlist = Allowlist.load(File.join(Dir.pwd, ALLOWED_DIR))
        todolist = Todolist.load(File.join(Dir.pwd, TODO_FILE))

        violations = Policy.new(
          snapshot: snapshot, allowlist: allowlist, todolist: todolist, provenance: provenance,
          excluded_sources: config.exclude_gems
        ).violations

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

      private

      # Whatever the application prints while booting must not end up mixed
      # into the (possibly JSON) report.
      def keeping_stdout_for_the_report
        original = $stdout
        $stdout = @stderr
        yield
      ensure
        $stdout = original
      end
    end
  end
end
