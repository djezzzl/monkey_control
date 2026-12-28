# frozen_string_literal: true

require_relative "violation"
require_relative "implementation"

module MonkeyControl
  # Finds every method or mixin a class carries that its owner didn't write,
  # and every plain-Ruby method it lost, and grades each one against the
  # allowlist and todo list.
  # @api private; see docs/api.md for the public API.
  class Policy
    Patch = Data.define(:class_name, :type, :name, :source, :location)

    REMOVAL_TYPES = {instance_method: :removed_instance_method, singleton_method: :removed_singleton_method}.freeze

    attr_reader :observed_patches
    # Mixins exempted as the owner's own on recorded caller evidence. They are
    # still observed, so approvals for them stay in place for evaluations
    # without that evidence (a snapshot captured after boot).
    attr_reader :owner_mixins

    # excluded_sources: source keys (gem names, "application"...) whose patches
    # are ignored altogether (watch.exclude_gems).
    # wired_mixins: [class name, module name] ancestors the booted framework
    # wired itself (see Bootstrap::Rails#wired_mixins).
    def initialize(snapshot:, allowlist:, todolist:, provenance:, excluded_sources: [], wired_mixins: [],
      track_changes: false, refresh_fingerprints: false, implementation: Implementation.new, on_unavailable: nil)
      @snapshot = snapshot
      @wired_mixins = wired_mixins.to_h { |pair| [pair, true] }
      @excluded_sources = excluded_sources
      @allowlist = allowlist
      @todolist = todolist
      @provenance = provenance
      @track_changes = track_changes
      @refresh_fingerprints = refresh_fingerprints
      @implementation = implementation
      @on_unavailable = on_unavailable
    end

    def violations
      @owner_mixins = []
      patches = @snapshot.classes.each_value
        .flat_map { |entry| patches_in(entry) }
        .reject { |patch| @excluded_sources.include?(patch.source.key) }
      @owner_mixins.reject! { |patch| @excluded_sources.include?(patch.source.key) }
      @observed_patches = patches + @owner_mixins
      identities = patches.group_by { |patch| approval_identity(patch) } if @track_changes
      patches.filter_map do |patch|
        ambiguous = @track_changes && Implementation::METHOD_TYPES.include?(patch.type) &&
          identities.fetch(approval_identity(patch)).length > 1
        grade(patch, ambiguous: ambiguous)
      end
    end

    private

    def approval_identity(patch)
      [patch.class_name, patch.type, patch.name, patch.source.key]
    end

    # The application's own classes are its business, whatever it mixes in or
    # lets gems generate on them (associations, enums...).
    def patches_in(entry)
      owner = @provenance.owner_of(entry.name)
      return [] if owner.application?

      methods = method_patches(entry, :instance_method, entry.instance_methods, owner) +
        method_patches(entry, :singleton_method, entry.singleton_methods, owner)
      methods + visibility_patches(entry, methods) +
        mixin_patches(entry, owner) +
        anonymous_mixin_patches(entry, owner) +
        removal_patches(entry)
    end

    def visibility_patches(entry, method_patches)
      patched = method_patches.to_h { |patch| [[patch.type, patch.name], true] }
      entry.method_visibilities.flat_map do |type, methods|
        overrides = entry.visibility_overrides.fetch(type, {})
        methods.filter_map do |name, visibility|
          next if patched.key?([type, name])

          original = @provenance.original_visibility(entry.name, type, name, inherited_from: overrides.fetch(name, []))
          next if original.nil? || original == visibility

          Patch.new(class_name: entry.name, type: :"#{type}_visibility_#{visibility}",
            name: name, source: Source::UNKNOWN, location: nil)
        end
      end
    end

    def method_patches(entry, type, methods, owner)
      methods.filter_map do |name, location|
        source = @provenance.method_source(entry.name, type, name, location)
        next if owner.same_party?(source)

        Patch.new(class_name: entry.name, type: type, name: name, source: source, location: location)
      end
    end

    # Mixing modules into your own class is ordinary design, as is mixing in
    # Ruby's own modules (Comparable, Enumerable...). A patch is someone
    # mixing their module into a class they don't own.
    def mixin_patches(entry, owner)
      {ancestor: entry.ancestors, singleton_ancestor: entry.singleton_ancestors}.flat_map do |type, module_names|
        module_names.filter_map do |module_name|
          next if @provenance.natural_mixin?(entry.name, type, module_name)
          next if type == :ancestor && @wired_mixins.key?([entry.name, module_name])

          source = @provenance.owner_of(module_name)
          next if source.core? || owner.same_party?(source)
          patch = Patch.new(class_name: entry.name, type: type, name: module_name, source: source, location: nil)
          next patch unless @provenance.mixed_in_by_owner?(entry.name, type, module_name, owner)

          @owner_mixins << patch
          nil
        end
      end
    end

    # A nameless module can't be allowlisted by name, so its methods are judged
    # one by one.
    def anonymous_mixin_patches(entry, owner)
      entry.anonymous_mixin_methods.flat_map do |type, methods|
        method_patches(entry, type, methods, owner)
      end
    end

    # Only classes plain Ruby defines have a known original state to lose
    # methods from.
    def removal_patches(entry)
      REMOVAL_TYPES.flat_map do |type, removal_type|
        @provenance.removed_methods(entry, type).map do |name|
          Patch.new(class_name: entry.name, type: removal_type, name: name,
            source: @provenance.removal_source, location: nil)
        end
      end
    end

    def grade(patch, ambiguous: false)
      key = patch.source.key
      previous = @allowlist.entry_for(patch.class_name, patch.type, patch.name, key)
      if @track_changes
        metadata = if ambiguous
          {"version" => nil, "location" => nil,
           "unavailable" => "multiple implementations share this approval identity"}
        else
          @implementation.capture(type: patch.type, name: patch.name,
            source: patch.source, location: patch.location)
        end
      end
      @on_unavailable&.call(patch, metadata["unavailable"]) if metadata && metadata["unavailable"]
      status = :unapproved
      if previous
        old_fingerprint = previous.implementation&.fetch("fingerprint", nil)
        fingerprint = metadata&.fetch("fingerprint", nil)
        if old_fingerprint && fingerprint && old_fingerprint != fingerprint
          status = :changed
        elsif @refresh_fingerprints && metadata
          status = :refresh
        else
          return nil
        end
      end

      severity = (status != :unapproved || @todolist.present?(patch.class_name, patch.type, patch.name, key)) ? :warning : :violation
      Violation.new(
        class_name: patch.class_name, type: patch.type, name: patch.name,
        source_gem: key, source_location: patch.location, severity: severity,
        status: status, implementation: metadata,
        previous_implementation: previous && (previous.implementation || {"location" => previous.source_location})
      )
    end
  end
end
