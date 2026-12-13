# frozen_string_literal: true

module MonkeyControl
  # @api private; see docs/api.md for the public API.
  module BootOutput
    # Redirect both Ruby output and STDOUT-bound loggers during application setup.
    # standard:disable Style/GlobalStdStream
    def self.redirect_to(stream)
      original = $stdout
      saved_stdout = STDOUT.dup
      STDOUT.reopen(stream)
      $stdout = stream
      yield
    ensure
      if saved_stdout
        STDOUT.reopen(saved_stdout)
        saved_stdout.close
      end
      $stdout = original
    end
    # standard:enable Style/GlobalStdStream
  end
end
