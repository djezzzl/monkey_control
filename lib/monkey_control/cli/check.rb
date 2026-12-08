# frozen_string_literal: true

require_relative "../config"
require_relative "../bootstrap"
require_relative "../scanner"
require_relative "../gem_attribution"
require_relative "../owning_gem"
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
        Bootstrap.create_for(config, app_root: Dir.pwd).load!

        snapshot = Scanner.new.call
        attribution = GemAttribution.from_bundler(app_root: Dir.pwd)
        owning_gem = OwningGem.new(snapshot, attribution)
        allowlist = Allowlist.load(File.join(Dir.pwd, ALLOWED_DIR))
        todolist = Todolist.load(File.join(Dir.pwd, TODO_FILE))

        violations = Policy.new(
          snapshot: snapshot, allowlist: allowlist, todolist: todolist,
          attribution: attribution, owning_gem: owning_gem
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
    end
  end
end

