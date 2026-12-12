# frozen_string_literal: true

module MonkeyControl
  # Only explicit decisions within this scan's observable scope can be stale.
  class StaleDecisions
    CURATED_PRESETS = %w[core rails].freeze

    attr_reader :warnings

    def initialize(allowlist:, todolist:, snapshot:, patches:, loaded_sources:, excluded_sources:,
      ruby_version:, rails_version:, owners:, preset: nil, baseline: nil)
      @allowlist = allowlist
      @todolist = todolist
      @excluded_sources = excluded_sources
      @ruby_version = ruby_version
      @rails_version = rails_version
      observed = patches.to_h { |patch| [[patch.class_name, patch.type, patch.name, patch.source.key], true] }
      @observed = observed
      @preset_entries = []
      preset_identities = {}
      explicit_identities = allowlist.gems.flat_map do |gem|
        allowlist.entries_for(gem).select { |entry| entry.origin == "explicit" }.map do |entry|
          [[entry.class_name, entry.type, entry.name, gem], true]
        end
      end.to_h
      allowlist.gems.each do |gem|
        allowlist.entries_for(gem).each do |entry|
          next if explicit_identities.key?([entry.class_name, entry.type, entry.name, gem])

          origin = if CURATED_PRESETS.include?(entry.origin)
            entry.origin
          elsif entry.origin.nil? && CURATED_PRESETS.include?(preset)
            if baseline.nil?
              :unavailable
            elsif baseline.allowed?(entry.class_name, entry.type, entry.name, gem)
              preset
            end
          end
          next unless origin

          preset_identities[[entry.class_name, entry.type, entry.name, gem]] = true
          @preset_entries << [gem, entry, origin] unless origin == :unavailable
        end
      end
      sources = (loaded_sources - excluded_sources - %w[unknown native-extension ruby-core]).to_h { |key| [key, true] }
      eligible = lambda do |entry, gem|
        owner = owners[entry.class_name]
        sources.key?(gem) && snapshot.classes.key?(entry.class_name) &&
          owner && !owner.application? && !owner.unknown? && !owner.native_extension? && owner.key != gem &&
          !observed.key?([entry.class_name, entry.type, entry.name, gem])
      end
      @warnings = allowlist.gems.flat_map do |gem|
        next [] unless allowlist.runtime_compatible?(gem, ruby_version: ruby_version, rails_version: rails_version)

        allowlist.entries_for(gem).filter_map do |entry|
          identity = [entry.class_name, entry.type, entry.name, gem]
          next if preset_identities.key?(identity)
          next if explicit_identities.key?(identity) && entry.origin != "explicit"

          warning(entry, gem, :stale_approval) if eligible.call(entry, gem)
        end
      end
      @warnings.concat(todolist.entries.filter_map do |entry|
        warning(entry, entry.source_gem, :stale_todo) if eligible.call(entry, entry.source_gem)
      end)
    end

    def cleanup_presets(gem: nil, class_name: nil)
      @preset_entries.each do |source, entry, origin|
        next unless selected?(source, entry.class_name, gem, class_name)
        next if @excluded_sources.include?(source)
        next unless @allowlist.runtime_compatible?(source, ruby_version: @ruby_version, rails_version: @rails_version)

        if @observed.key?([entry.class_name, entry.type, entry.name, source])
          if entry.origin.nil?
            @allowlist.replace(gem: source, class_name: entry.class_name, type: entry.type, name: entry.name,
              source_location: entry.source_location, implementation: entry.implementation, origin: origin)
          end
        else
          @allowlist.remove(entry.class_name, entry.type, entry.name, source)
        end
      end
    end

    def prune(gem: nil, class_name: nil)
      selected = warnings.select do |warning|
        selected?(warning.source_gem, warning.class_name, gem, class_name)
      end
      selected.each do |warning|
        list = (warning.status == :stale_approval) ? @allowlist : @todolist
        list.remove(warning.class_name, warning.type, warning.name, warning.source_gem)
      end
      selected.length
    end

    private

    def selected?(source, target, gem, class_name)
      (gem.to_s.strip.empty? || source == gem) &&
        (class_name.to_s.strip.empty? || target == class_name)
    end

    def warning(entry, gem, status)
      Violation.new(class_name: entry.class_name, type: entry.type, name: entry.name,
        source_gem: gem, source_location: entry.source_location, severity: :warning, status: status)
    end
  end
end
