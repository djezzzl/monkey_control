# frozen_string_literal: true

require_relative "runtime_evaluation"
require_relative "boot_output"

module MonkeyControl
  # Explicit, read-only check of the exercised runtime, without booting it again.
  module TestSuite
    @app_root = Dir.pwd.freeze
    @pid = Process.pid

    def self.check(stdout: $stdout, stderr: $stderr, format: :human)
      return 0 unless Process.pid == @pid
      return @status if defined?(@status)

      @status = evaluate(stdout: stdout, stderr: stderr, format: format)
    end

    def self.evaluate(stdout:, stderr:, format:)
      config = Config.load(File.join(@app_root, RuntimeEvaluation::CONFIG_FILE))
      allowlist = Allowlist.load(File.join(@app_root, RuntimeEvaluation::ALLOWED_DIR))
      todolist = Todolist.load(File.join(@app_root, RuntimeEvaluation::TODO_FILE))
      # Bundler may discover its Gemfile lazily, after the suite has changed cwd.
      violations = BootOutput.redirect_to(stderr) do
        Dir.chdir(@app_root) do
          RuntimeEvaluation.violations(snapshot: Scanner.new.call, config: config,
            allowlist: allowlist, todolist: todolist, app_root: @app_root)
        end
      end
      Reporter.new(io: stdout, format: format).report(violations)
      RuntimeEvaluation.exit_status(violations, strict: config.strict, strict_todo: config.strict_todo)
    rescue => e
      stderr.puts "Error: #{e.class}: #{e.message}"
      2
    end
    private_class_method :evaluate
  end
end
