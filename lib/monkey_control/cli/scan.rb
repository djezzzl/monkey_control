# frozen_string_literal: true

require_relative "../../monkey_control"
require_relative "../boot_output"

module MonkeyControl
  class CLI
    # All commands must see the same attributed patches, including app boot hooks.
    class Scan
      CONFIG_FILE = ".monkey_control.yml"
      ALLOWED_DIR = ".monkey_control/allowed"
      TODO_FILE = ".monkey_control/todo.yml"

      attr_reader :stale_decisions

      def initialize(config, stderr)
        @config = config
        @stderr = stderr
      end

      def call(allowlist:, todolist:, refresh_fingerprints: false)
        # Scan before STDOUT is restored: IO#reopen resets its class, dropping
        # any singleton methods the boot defined on it.
        bootstrap = Bootstrap.create_for(@config, app_root: Dir.pwd)
        snapshot = BootOutput.redirect_to(@stderr) do
          bootstrap.load!
          Scanner.new.call
        end
        attribution = SourceAttribution.from_bundler(app_root: Dir.pwd)
        provenance = Provenance.new(
          snapshot: snapshot,
          pristine: PristineRuby.capture,
          attribution: attribution
        )
        policy = Policy.new(
          snapshot: snapshot, allowlist: allowlist, todolist: todolist, provenance: provenance,
          excluded_sources: @config.exclude_gems, wired_mixins: bootstrap.wired_mixins, track_changes: @config.track_changes,
          refresh_fingerprints: refresh_fingerprints,
          on_unavailable: ->(patch, reason) {
            @stderr.puts "Change tracking unavailable for #{patch.class_name} #{patch.type} #{patch.name} (#{patch.source.key}): #{reason}."
          }
        )
        violations = policy.violations
        sources = $LOADED_FEATURES.map { |path| attribution.source_for(path).key } +
          policy.observed_patches.map { |patch| patch.source.key } + ["application"]
        baseline = Presets.new.allowlist(preset: @config.preset, ruby: RUBY_VERSION,
          rails: rails_version, required: false)
        @stale_decisions = StaleDecisions.new(allowlist: allowlist, todolist: todolist,
          snapshot: snapshot, patches: policy.observed_patches, loaded_sources: sources.uniq,
          excluded_sources: @config.exclude_gems, ruby_version: RUBY_VERSION, rails_version: rails_version,
          owners: snapshot.classes.to_h { |name, _| [name, provenance.owner_of(name)] },
          preset: @config.preset, baseline: baseline)
        violations
      end

      def rails_version
        defined?(::Rails::VERSION::STRING) ? ::Rails::VERSION::STRING : nil
      end
    end
  end
end
