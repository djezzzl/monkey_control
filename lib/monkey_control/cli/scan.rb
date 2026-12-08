# frozen_string_literal: true

require_relative "../../monkey_control"

module MonkeyControl
  class CLI
    # All commands must see the same attributed patches, including app boot hooks.
    class Scan
      CONFIG_FILE = ".monkey_control.yml"
      ALLOWED_DIR = ".monkey_control/allowed"
      TODO_FILE = ".monkey_control/todo.yml"

      def initialize(config, stderr)
        @config = config
        @stderr = stderr
      end

      def call(allowlist:, todolist:)
        keeping_stdout_for_the_report { Bootstrap.create_for(@config, app_root: Dir.pwd).load! }
        snapshot = Scanner.new.call
        provenance = Provenance.new(
          snapshot: snapshot,
          pristine: PristineRuby.capture,
          attribution: SourceAttribution.from_bundler(app_root: Dir.pwd)
        )
        Policy.new(
          snapshot: snapshot, allowlist: allowlist, todolist: todolist, provenance: provenance,
          excluded_sources: @config.exclude_gems
        ).violations
      end

      def rails_version
        defined?(::Rails::VERSION::STRING) ? ::Rails::VERSION::STRING : nil
      end

      private

      # Keep application output out of reports and interactive prompts.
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
