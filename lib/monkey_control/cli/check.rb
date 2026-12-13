# frozen_string_literal: true

module MonkeyControl
  class CLI
    class Check
      def initialize(options, stdout, stderr)
        @options = options
        @stdout = stdout
        @stderr = stderr
      end

      def run
        result = Evaluation.new(app_root: Dir.pwd, diagnostics: @stderr).call
        Reporter.new(io: @stdout, format: @options[:format].to_sym).report(result.findings)
        result.failed?(strict: @options[:strict]) ? CLI::EXIT_VIOLATIONS : CLI::EXIT_SUCCESS
      end
    end
  end
end
