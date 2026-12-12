# frozen_string_literal: true

module MonkeyControl
  # Only explicit decisions within this scan's observable scope can be stale.
  class StaleDecisions
    attr_reader :warnings

    def initialize(allowlist:, todolist:, snapshot:, patches:, loaded_sources:, excluded_sources:,
      ruby_version:, rails_version:, owners:)
      @allowlist = allowlist
      @todolist = todolist
      observed = patches.to_h { |patch| [[patch.class_name, patch.type, patch.name, patch.source.key], true] }
      sources = (loaded_sources - excluded_sources - %w[unknown native-extension ruby-core]).to_h { |key| [key, true] }
      eligible = lambda do |entry, gem|
        owner = owners[entry.class_name]
        sources.key?(gem) && snapshot.classes.key?(entry.class_name) &&
          owner && !owner.application? && owner.key != gem &&
          !observed.key?([entry.class_name, entry.type, entry.name, gem])
      end
      @warnings = allowlist.gems.flat_map do |gem|
        next [] unless allowlist.runtime_compatible?(gem, ruby_version: ruby_version, rails_version: rails_version)

        allowlist.entries_for(gem).filter_map do |entry|
          warning(entry, gem, :stale_approval) if eligible.call(entry, gem)
        end
      end
      @warnings.concat(todolist.entries.filter_map do |entry|
        warning(entry, entry.source_gem, :stale_todo) if eligible.call(entry, entry.source_gem)
      end)
    end

    def prune(gem: nil, class_name: nil)
      selected = warnings.select do |warning|
        (gem.to_s.strip.empty? || warning.source_gem == gem) &&
          (class_name.to_s.strip.empty? || warning.class_name == class_name)
      end
      selected.each do |warning|
        list = (warning.status == :stale_approval) ? @allowlist : @todolist
        list.remove(warning.class_name, warning.type, warning.name, warning.source_gem)
      end
      selected.length
    end

    private

    def warning(entry, gem, status)
      Violation.new(class_name: entry.class_name, type: entry.type, name: entry.name,
        source_gem: gem, source_location: entry.source_location, severity: :warning, status: status)
    end
  end
end
