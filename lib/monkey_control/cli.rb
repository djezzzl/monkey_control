# frozen_string_literal: true

require "thor"

module MonkeyControl
  class CLI < Thor
    EXIT_SUCCESS = 0
    EXIT_VIOLATIONS = 1
    EXIT_USER_ERROR = 2
    EXIT_UNEXPECTED = 3

    def self.exit_on_failure?
      true
    end

    def self.start_with_exit_code(argv)
      Thread.current[:monkey_control_exit_code] = EXIT_SUCCESS
      # debug: Thor raises its own errors (bad options, unknown commands) instead
      # of exiting 1, so they map to EXIT_USER_ERROR below.
      start(argv, debug: true)
      Thread.current[:monkey_control_exit_code]
    rescue MonkeyControl::ConfigError, MonkeyControl::BaselineNotFoundError => e
      warn "Error: #{e.message}"
      EXIT_USER_ERROR
    rescue MonkeyControl::BootstrapError => e
      warn "Bootstrap failed: #{e.message}"
      EXIT_USER_ERROR
    rescue Thor::Error => e
      warn "Error: #{e.message}"
      EXIT_USER_ERROR
    rescue => e
      warn "Unexpected error: #{e.class}: #{e.message}"
      warn "Run with --verbose for a backtrace." unless argv.include?("--verbose")
      warn e.backtrace if argv.include?("--verbose")
      EXIT_UNEXPECTED
    end

    desc "init", "Initialize MonkeyControl in this project"
    option :preset, type: :string, enum: %w[core rails current], desc: "Baseline preset to seed from"
    option :bootstrap, type: :string, enum: %w[rails bundler], desc: "Override bootstrap auto-detection"
    option :force, type: :boolean, default: false, desc: "Replace existing config and allowlists"
    def init
      require_relative "cli/init"
      Thread.current[:monkey_control_exit_code] =
        MonkeyControl::CLI::Init.new(options, $stdout, $stderr).run
    end

    desc "check", "Check the application for unapproved monkey patches"
    option :format, type: :string, default: "human", enum: %w[human json]
    option :strict, type: :boolean, default: nil, desc: "Override config strict setting"
    def check
      require_relative "cli/check"
      Thread.current[:monkey_control_exit_code] =
        MonkeyControl::CLI::Check.new(options, $stdout, $stderr).run
    end

    desc "review", "Walk through violations interactively"
    option :gem, type: :string, desc: "Only review violations from this gem"
    option :class, type: :string, desc: "Only review violations on this class"
    option :batch, type: :string, enum: %w[allow todo], desc: "Bulk action (requires --gem or --class)"
    def review
      require_relative "cli/review"
      Thread.current[:monkey_control_exit_code] =
        MonkeyControl::CLI::Review.new(options, $stdin, $stdout, $stderr).run
    end
  end
end
