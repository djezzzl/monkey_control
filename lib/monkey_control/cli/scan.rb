# frozen_string_literal: true

require_relative "../../monkey_control"
require_relative "../boot_output"
require_relative "../runtime_evaluation"

module MonkeyControl
  class CLI
    # All commands must see the same attributed patches, including app boot hooks.
    class Scan
      CONFIG_FILE = RuntimeEvaluation::CONFIG_FILE
      ALLOWED_DIR = RuntimeEvaluation::ALLOWED_DIR
      TODO_FILE = RuntimeEvaluation::TODO_FILE

      def initialize(config, stderr)
        @config = config
        @stderr = stderr
      end

      def call(allowlist:, todolist:)
        # Scan before STDOUT is restored: IO#reopen resets its class, dropping
        # any singleton methods the boot defined on it.
        snapshot = BootOutput.redirect_to(@stderr) do
          Bootstrap.create_for(@config, app_root: Dir.pwd).load!
          Scanner.new.call
        end
        RuntimeEvaluation.violations(snapshot: snapshot, config: @config,
          allowlist: allowlist, todolist: todolist, app_root: Dir.pwd)
      end

      def rails_version
        defined?(::Rails::VERSION::STRING) ? ::Rails::VERSION::STRING : nil
      end
    end
  end
end
