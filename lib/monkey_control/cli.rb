# frozen_string_literal: true

require "thor"

module MonkeyControl
  # @api private; see docs/api.md for the public API.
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

    # Boolean spellings Thor accepts for `--verbose VALUE` and `--verbose=VALUE`.
    VERBOSE_TRUE = %w[true TRUE t T].freeze
    VERBOSE_FALSE = %w[false FALSE f F].freeze
    VERBOSE_ARGS = (%w[--verbose --no-verbose --skip-verbose] +
      (VERBOSE_TRUE + VERBOSE_FALSE).map { |value| "--verbose=#{value}" }).freeze

    # Effective --verbose value; the last occurrence wins, like Thor's parser.
    def self.verbose?(argv)
      verbose = false
      argv.each_with_index do |arg, index|
        if arg == "--verbose"
          verbose = !VERBOSE_FALSE.include?(argv[index + 1])
        elsif arg.start_with?("--verbose=")
          verbose = VERBOSE_TRUE.include?(arg.delete_prefix("--verbose="))
        elsif arg == "--no-verbose" || arg == "--skip-verbose"
          verbose = false
        end
      end
      verbose
    end

    def self.verbose_argument?(argv, index)
      arg = argv[index]
      VERBOSE_ARGS.include?(arg) ||
        ((VERBOSE_TRUE + VERBOSE_FALSE).include?(arg) && index.positive? && argv[index - 1] == "--verbose")
    end

    # Thor treats options before the command name as a bare invocation and prints
    # help with exit 0, so `--verbose check` would skip the check. Move only the
    # command name to the front, keeping option order (and override precedence).
    def self.normalize_argv(argv)
      command_at = argv.each_index.find do |index|
        all_commands.key?(argv[index]) && !(index.positive? && value_option?(argv[index - 1]))
      end
      if command_at&.positive? && argv.first.start_with?("-")
        argv = [argv[command_at]] + argv[0...command_at] + argv[(command_at + 1)..]
      end
      others = argv.each_index.reject { |index| verbose_argument?(argv, index) }.map { |index| argv[index] }
      return ["version"] if others.any? && (others - VERSION_FLAGS).empty?
      # Anything else Thor would still treat as a bare invocation (help, exit 0),
      # such as an abbreviated command after an option, must not pass silently.
      if argv.first.to_s.start_with?("-") && others.any? { |arg| !arg.start_with?("-") }
        raise Thor::Error, "Could not find a command in #{argv.join(" ").inspect}; put options after a full command name, e.g. `monkey_control check --verbose`."
      end
      # Thor only understands `help <command>`; accept the conventional `<command> --help` too.
      return ["help", argv.first] if argv.length > 1 && all_commands.key?(argv.first) && argv.intersect?(HELP_FLAGS)

      argv
    end

    # Options whose next argument is a value (e.g. `--gem check`), not a command.
    def self.value_option?(arg)
      all_commands.values.flat_map { |command| command.options.values }
        .reject(&:boolean?).flat_map { |option| [option.switch_name, *option.aliases] }.include?(arg)
    end

    def self.start_with_exit_code(argv)
      Thread.current[:monkey_control_exit_code] = EXIT_SUCCESS
      verbose = verbose?(argv)
      argv = normalize_argv(argv)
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
