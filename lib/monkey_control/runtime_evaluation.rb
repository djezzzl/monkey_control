# frozen_string_literal: true

require_relative "../monkey_control"

module MonkeyControl
  # Shared policy evaluation for boot-time and already-loaded runtime checks.
  module RuntimeEvaluation
    CONFIG_FILE = ".monkey_control.yml"
    ALLOWED_DIR = ".monkey_control/allowed"
    TODO_FILE = ".monkey_control/todo.yml"

    def self.violations(snapshot:, config:, allowlist:, todolist:, app_root:)
      provenance = Provenance.new(
        snapshot: snapshot,
        pristine: PristineRuby.capture,
        attribution: SourceAttribution.from_bundler(app_root: app_root)
      )
      Policy.new(
        snapshot: snapshot, allowlist: allowlist, todolist: todolist, provenance: provenance,
        excluded_sources: config.exclude_gems
      ).violations
    end

    def self.exit_status(violations, strict:, strict_todo:)
      (strict && violations.any? { |v| v.severity != :warning || strict_todo }) ? 1 : 0
    end
  end
end
