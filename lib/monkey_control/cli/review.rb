# frozen_string_literal: true

module MonkeyControl
  class CLI
    class Review
      def initialize(options, stdin, stdout, stderr)
        @options = options
        @stdin = stdin
        @stdout = stdout
        @stderr = stderr
      end

      def run
        @stderr.puts "review not yet implemented"
        MonkeyControl::CLI::EXIT_USER_ERROR
      end
    end
  end
end

