# frozen_string_literal: true

module MonkeyControl
  class CLI
    class Init
      def initialize(options, stdout, stderr)
        @options = options
        @stdout = stdout
        @stderr = stderr
      end

      def run
        @stderr.puts "init not yet implemented"
        MonkeyControl::CLI::EXIT_USER_ERROR
      end
    end
  end
end

