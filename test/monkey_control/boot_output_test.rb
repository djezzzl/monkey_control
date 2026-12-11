# frozen_string_literal: true

require "test_helper"
require "open3"

class MonkeyControl::BootOutputTest < Minitest::Test
  LIB = File.expand_path("../../lib", __dir__)

  def run_script(script)
    Open3.capture3(RbConfig.ruby, "-I", LIB, "-e", <<~RUBY)
      require "monkey_control/boot_output"
      require "stringio"
      Thread.new { sleep 8; Process.exit!(124) }
      #{script}
    RUBY
  end

  def test_failed_forwarding_unblocks_large_writes_and_restores_stdout
    stdout, stderr, status = run_script(<<~RUBY)
      original = $stdout
      original_sync = STDOUT.sync
      def STDOUT.monkey_control_stdout_marker
        true
      end
      destination = StringIO.new
      destination.close
      begin
        MonkeyControl::BootOutput.redirect_to(destination) { STDOUT.write("x" * 100_000) }
      rescue IOError => error
        failure = error.message
      end
      abort "stdout reassigned" unless $stdout.equal?(original)
      abort "stdout sync changed" unless STDOUT.sync == original_sync
      abort "stdout singleton lost" unless STDOUT.monkey_control_stdout_marker
      abort "forwarding failure hidden" unless failure&.include?("not opened for writing")
      STDOUT.puts "restored"
    RUBY
    assert_equal 0, status.exitstatus, stderr
    assert_equal "restored\n", stdout
    assert_empty stderr
  end

  def test_failed_cleanup_flush_still_restores_stdout_and_singleton_class
    stdout, stderr, status = run_script(<<~RUBY)
      original = $stdout
      original_sync = STDOUT.sync
      def STDOUT.monkey_control_stdout_marker
        true
      end
      def STDOUT.flush
        @flushes = (@flushes || 0) + 1
        raise IOError, "flush failed" if @flushes == 2
        super
      end
      begin
        MonkeyControl::BootOutput.redirect_to(StringIO.new) { STDOUT.puts "diagnostic" }
      rescue IOError => error
        abort error.message unless error.message == "flush failed"
      end
      abort "stdout reassigned" unless $stdout.equal?(original)
      abort "stdout sync changed" unless STDOUT.sync == original_sync
      abort "stdout singleton lost" unless STDOUT.monkey_control_stdout_marker
      STDOUT.puts "restored"
    RUBY
    assert_equal 0, status.exitstatus, stderr
    assert_equal "restored\n", stdout
    assert_empty stderr
  end

  def test_failed_redirection_setup_preserves_stdout
    stdout, stderr, status = run_script(<<~RUBY)
      original = $stdout
      original_sync = STDOUT.sync
      def STDOUT.monkey_control_stdout_marker
        true
      end
      reader, writer = IO.pipe
      writer.close
      begin
        MonkeyControl::BootOutput.redirect_to(writer) { abort "ran block" }
      rescue IOError
      end
      reader.close
      abort "stdout reassigned" unless $stdout.equal?(original)
      abort "stdout sync changed" unless STDOUT.sync == original_sync
      abort "stdout singleton lost" unless STDOUT.monkey_control_stdout_marker
      STDOUT.puts "restored"
    RUBY
    assert_equal 0, status.exitstatus, stderr
    assert_equal "restored\n", stdout
    assert_empty stderr
  end
end
