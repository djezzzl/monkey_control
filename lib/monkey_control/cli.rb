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

    HELP_FLAGS = %w[-h --help].freeze

    class_option :verbose, type: :boolean, default: false, desc: "Print a backtrace for unexpected errors"

    VERSION_FLAGS = %w[--version -v].freeze

    map VERSION_FLAGS => :version

    def self.start_with_exit_code(argv)
      Thread.current[:monkey_control_exit_code] = EXIT_SUCCESS
      # Thor treats options before the command name as a bare invocation and prints
      # help with exit 0, so `--verbose check` would skip the check; move them after.
      command_at = argv.index { |arg| all_commands.key?(arg) }
      argv = argv[command_at..] + argv[0...command_at] if command_at&.positive? && argv.first.start_with?("-")
      argv = ["version"] if argv.intersect?(VERSION_FLAGS) && (argv - VERSION_FLAGS - ["--verbose"]).empty?
      # Thor only understands `help <command>`; accept the conventional `<command> --help` too.
      argv = ["help", argv.first] if argv.length > 1 && all_commands.key?(argv.first) && argv.intersect?(HELP_FLAGS)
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
      verbose = argv.intersect?(%w[--verbose --verbose=true])
      warn "Run with --verbose for a backtrace." unless verbose
      warn e.backtrace if verbose
      EXIT_UNEXPECTED
    end

    desc "init --preset none|current|ruby|rails", "Initialize MonkeyControl with an explicit trust choice"
    option :preset, type: :string, enum: %w[none current ruby rails],
      desc: "Required: none (review all), current (trust observed state), ruby (free Ruby baseline), rails (free Ruby and Rails baseline)"
    option :bootstrap, type: :string, enum: %w[rails bundler], desc: "Override bootstrap auto-detection"
    option :force, type: :boolean, default: false,
      desc: "Merge explicit approvals, preserve todo/config settings; reject unknown files in allowed/"
    option :prune, type: :boolean, default: false, desc: "Remove unused decisions within this scan's scope"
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

    desc "version", "Print the MonkeyControl version"
    def version
      $stdout.puts MonkeyControl::VERSION
    end

    desc "review", "Walk through violations interactively"
    option :gem, type: :string, desc: "Only review this source key (gem name, application, etc.)"
    option :class, type: :string, desc: "Only review violations on this class"
    option :batch, type: :string, enum: %w[allow todo], desc: "Bulk action (requires --gem, --class, or explicit --all)"
    option :all, type: :boolean, default: false, desc: "Explicitly permit an unfiltered --batch allow|todo"
    option :refresh_fingerprints, type: :boolean, default: false,
      desc: "Also review existing method approvals to explicitly capture fingerprints (requires track_changes)"
    option :prune, type: :boolean, default: false, desc: "Remove unused decisions, honoring --gem and --class filters"
    def review
      require_relative "cli/review"
      Thread.current[:monkey_control_exit_code] =
        MonkeyControl::CLI::Review.new(options, $stdin, $stdout, $stderr).run
    end
  end
end
