# frozen_string_literal: true

require "minitest"
require_relative "test_suite"

module MonkeyControl
  module Minitest
    def self.install!
      return if @installed

      @installed = true
      pid = Process.pid
      ::Minitest.after_run do
        next unless Process.pid == pid

        # Minitest sets its suite exit status after after_run callbacks finish.
        # Register here, not at require time, so autorun load order cannot put
        # the scan before the tests or hide their failure status.
        at_exit do
          next unless Process.pid == pid

          previous = $!
          status = TestSuite.check
          exit status if status != 0 && (previous.nil? || (previous.is_a?(SystemExit) && previous.success?))
        end
      end
    end
  end
end

MonkeyControl::Minitest.install!
