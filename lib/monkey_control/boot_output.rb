# frozen_string_literal: true

module MonkeyControl
  module BootOutput
    # Redirect both Ruby output and STDOUT-bound loggers during application setup.
    # standard:disable Style/GlobalStdStream
    def self.redirect_to(stream, &block)
      target = IO.try_convert(stream)
      return redirect_io_to(target, stream, &block) if target

      IO.pipe do |reader, writer|
        copy = Thread.new do
          Thread.current.report_on_exception = false
          begin
            IO.copy_stream(reader, stream)
          ensure
            reader.close
          end
        end
        begin
          redirect_io_to(writer, stream, &block)
        ensure
          begin
            writer.close
          ensure
            copy.value
          end
        end
      end
    end

    def self.redirect_io_to(target, stream)
      original = $stdout
      original_sync = STDOUT.sync
      STDOUT.flush
      saved_stdout = STDOUT.dup
      # Reopening STDOUT itself discards its singleton class and app patches.
      descriptor = IO.for_fd(STDOUT.fileno, autoclose: false)
      descriptor.reopen(target)
      # A failed destination must not leave buffered diagnostics to leak after
      # the descriptor is restored.
      STDOUT.sync = true
      $stdout = stream
      yield
    ensure
      begin
        if descriptor && saved_stdout
          begin
            STDOUT.flush
          ensure
            descriptor.reopen(saved_stdout)
          end
        end
      ensure
        $stdout = original
        begin
          STDOUT.sync = original_sync unless original_sync.nil?
        ensure
          saved_stdout&.close
        end
      end
    end
    private_class_method :redirect_io_to
    # standard:enable Style/GlobalStdStream
  end
end
