# frozen_string_literal: true

require_relative "boot_output"

module MonkeyControl
  # Evaluates a loaded runtime the way `monkey_control check` does: stored
  # decisions, the pristine Ruby comparison, source attribution, the
  # framework's own wiring, provenance, and policy. `check`, `review` and
  # `init` run through it too, so no caller can drift from what `check`
  # reports.
  #
  # Public API (see docs/api.md): .capture_snapshot, .new(app_root:,
  # diagnostics:), #call(snapshot:, since:), and Result.
  class Evaluation
    CONFIG_FILE = ".monkey_control.yml"
    ALLOWED_DIR = ".monkey_control/allowed"
    TODO_FILE = ".monkey_control/todo.yml"

    # What an evaluation found. Public API: #findings, #violations,
    # #unused_decisions, #gating_findings and #failed?.
    class Result
      # Findings come from ObjectSpace iteration, whose order varies between
      # identical runs; sort them so reports and saved approvals are stable.
      ORDER = lambda do |finding|
        path, line = finding.source_location
        [finding.class_name.to_s, finding.type.to_s, finding.name.to_s, finding.source_gem.to_s,
          path.to_s, line.to_i, finding.status.to_s, finding.severity.to_s]
      end
      private_constant :ORDER

      # Patches graded by policy: unapproved patches, todo debt and changed
      # approvals, as MonkeyControl::Violation objects.
      attr_reader :violations
      # Approvals and todo entries that matched no observed patch.
      attr_reader :unused_decisions
      # @api private Used by the CLI to prune and save decisions.
      attr_reader :config, :stale_decisions, :rails_version, :owner_mixins

      def initialize(violations:, unused_decisions:, config:, stale_decisions:, rails_version:, owner_mixins: [])
        @violations = violations.sort_by(&ORDER).freeze
        @unused_decisions = unused_decisions.sort_by(&ORDER).freeze
        @config = config
        @stale_decisions = stale_decisions
        @rails_version = rails_version
        @owner_mixins = owner_mixins.freeze
        freeze
      end

      # Everything `check` reports, in its order: violations, then unused
      # decisions, each sorted by class, type, name, source and location.
      def findings
        violations + unused_decisions
      end

      # Findings that fail the run under the config's strict_* settings.
      def gating_findings
        findings.select do |finding|
          if %i[stale_approval stale_todo].include?(finding.status)
            @config.strict_stale
          elsif finding.status == :changed
            @config.strict_changes
          else
            finding.severity != :warning || @config.strict_todo
          end
        end
      end

      # Whether `check` would exit 1. strict: overrides the config's strict.
      def failed?(strict: nil)
        (strict.nil? ? @config.strict : strict) && gating_findings.any?
      end
    end

    # Captures this process's runtime for a later #call(snapshot:) or
    # #call(since:). Treat the result as opaque and use it only in this process
    # with this MonkeyControl version.
    def self.capture_snapshot
      MixinRecorder.install
      Scanner.new.call
    end

    # Loads and validates .monkey_control.yml, approvals and todo debt from
    # app_root once, so every #call grades against the same decisions. Nothing
    # is ever written.
    # app_root: the application root; code under it is the application's.
    # Bundler still finds the Gemfile from BUNDLE_GEMFILE or the current
    # directory, so evaluate from app_root.
    # diagnostics: receives change-tracking notices (#puts) and, when #call
    # boots, the application's output, which needs a real IO such as $stderr.
    # config, allowlist, todolist, refresh_fingerprints: @api private, for
    # the commands that write decisions.
    def initialize(app_root: Dir.pwd, diagnostics: $stderr,
      config: nil, allowlist: nil, todolist: nil, refresh_fingerprints: false)
      @app_root = File.expand_path(app_root)
      @diagnostics = diagnostics
      @config = config || Config.load(path(CONFIG_FILE))
      @allowlist = allowlist || Allowlist.load(path(ALLOWED_DIR))
      @todolist = todolist || Todolist.load(path(TODO_FILE))
      @refresh_fingerprints = refresh_fingerprints
    end

    # snapshot: a runtime this already loaded process captured with
    # .capture_snapshot; nil boots the application (with its output sent to
    # diagnostics) and scans it, as `check` does.
    # since: an earlier snapshot of this process; only findings it did not
    # already have (by class, type, name, source and location) are reported,
    # and unused decisions are not, since they describe a whole runtime.
    def call(snapshot: nil, since: nil)
      bootstrap = Bootstrap.create_for(@config, app_root: @app_root)
      snapshot ||= boot_and_scan(bootstrap)
      pristine = PristineRuby.capture
      attribution = SourceAttribution.from_bundler(app_root: @app_root)
      provenance = Provenance.new(snapshot: snapshot, pristine: pristine, attribution: attribution)
      policy = policy_for(snapshot, provenance, bootstrap.wired_mixins, on_unavailable: method(:report_unavailable))
      violations = policy.violations
      rails_version = defined?(::Rails::VERSION::STRING) ? ::Rails::VERSION::STRING : nil

      if since
        earlier = Provenance.new(snapshot: since, pristine: pristine, attribution: attribution)
        known = policy_for(since, earlier, bootstrap.wired_mixins).violations.to_h { |v| [change_key(v), true] }
        violations = violations.reject { |violation| known.key?(change_key(violation)) }
      else
        stale = stale_decisions(snapshot, policy, provenance, attribution, rails_version)
      end

      Result.new(violations: violations, unused_decisions: stale ? stale.warnings : [],
        config: @config, stale_decisions: stale, rails_version: rails_version, owner_mixins: policy.owner_mixins)
    end

    private

    def path(relative)
      File.join(@app_root, relative)
    end

    # Scan before STDOUT is restored: IO#reopen resets its class, dropping any
    # singleton methods the boot defined on it.
    def boot_and_scan(bootstrap)
      unless IO.try_convert(@diagnostics)
        raise ArgumentError, "diagnostics must be an IO, such as $stderr or a File, to receive boot output; got #{@diagnostics.class}"
      end

      BootOutput.redirect_to(@diagnostics) do
        MixinRecorder.install
        bootstrap.load!
        Scanner.new.call
      end
    end

    def policy_for(snapshot, provenance, wired_mixins, on_unavailable: nil)
      Policy.new(
        snapshot: snapshot, allowlist: @allowlist, todolist: @todolist, provenance: provenance,
        excluded_sources: @config.exclude_gems, wired_mixins: wired_mixins, track_changes: @config.track_changes,
        refresh_fingerprints: @refresh_fingerprints, on_unavailable: on_unavailable
      )
    end

    def report_unavailable(patch, reason)
      @diagnostics.puts "Change tracking unavailable for #{patch.class_name} #{patch.type} #{patch.name} (#{patch.source.key}): #{reason}."
    end

    def stale_decisions(snapshot, policy, provenance, attribution, rails_version)
      sources = $LOADED_FEATURES.map { |feature| attribution.source_for(feature).key } +
        policy.observed_patches.map { |patch| patch.source.key } + ["application"]
      baseline = Presets.new.allowlist(preset: @config.preset, ruby: RUBY_VERSION,
        rails: rails_version, required: false)
      StaleDecisions.new(allowlist: @allowlist, todolist: @todolist,
        snapshot: snapshot, patches: policy.observed_patches, loaded_sources: sources.uniq,
        excluded_sources: @config.exclude_gems, ruby_version: RUBY_VERSION, rails_version: rails_version,
        owners: snapshot.classes.to_h { |name, _| [name, provenance.owner_of(name)] },
        preset: @config.preset, baseline: baseline)
    end

    # A finding at a new location is a new change even under the same identity.
    def change_key(violation)
      [violation.class_name, violation.type, violation.name, violation.source_gem, violation.source_location]
    end
  end
end
