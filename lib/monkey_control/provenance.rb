# frozen_string_literal: true

require_relative "source"

module MonkeyControl
  # Answers "who wrote this?" for classes, methods and mixins of a scan.
  #
  # A class plain Ruby already defines is owned by whoever wrote most of its
  # plain-Ruby methods (Ruby itself, or e.g. RubyGems); any other class by
  # whoever first defined its constant. A method or mixin is attributed by its
  # own location, with code identical to plain Ruby attributed to the owner.
  # @api private; see docs/api.md for the public API.
  class Provenance
    CONSTANT_LOCATOR = lambda do |name|
      Object.const_source_location(name)&.first
    rescue NameError
      nil
    end

    def initialize(snapshot:, pristine:, attribution:, constant_locator: CONSTANT_LOCATOR)
      @snapshot = snapshot
      @pristine = pristine
      @attribution = attribution
      @constant_locator = constant_locator
      @owners = {}
    end

    def owner_of(class_name)
      @owners.fetch(class_name) { @owners[class_name] = compute_owner(class_name) }
    end

    def method_source(class_name, type, name, location)
      return owner_of(class_name) if @pristine.method?(class_name, type, name, location)

      owner = owner_of(class_name)
      actor = method_actor_source(class_name, type, name, owner)
      if location
        source = @attribution.source_for(location.first)
        return actor if owner.same_party?(source) && actor && !owner.same_party?(actor)

        return source
      end

      actor || native_method_source(class_name)
    end

    def method_made_by_owner?(class_name, type, name, location, owner)
      return false unless location

      source = @attribution.source_for(location.first)
      return false if owner.same_party?(source)

      direct_paths = @snapshot.method_actors.fetch([class_name, type, name], [])
      return false if direct_paths.include?(location.first)

      # A wrapper library can redefine a just-declared method from method_added.
      # Treat the declaration source as its actor only when it also owns the
      # define_method call and the resulting wrapper comes from a different file.
      source.same_party?(method_actor_source(class_name, type, name, owner)) &&
        @snapshot.method_definition_actors.fetch([class_name, type, name], []).any? do |path|
          owner.same_party?(@attribution.source_for(path))
        end
    end

    def mixed_in_by_owner?(class_name, type, module_name, owner)
      paths = @snapshot.mixin_actors[[class_name, type, module_name]]
      paths && !paths.empty? && paths.all? { |path| owner.same_party?(@attribution.source_for(path)) }
    end

    def removed_methods(entry, type)
      @pristine.removed_methods(entry, type)
    end

    # A removal leaves no source location behind, and Ruby offers no cheap,
    # complete way to see who performed it, so it is never attributed to a
    # party that could vouch for it.
    def removal_source
      Source::UNKNOWN
    end

    # Mixed in by plain Ruby itself (e.g. Kernel into Object)?
    def natural_mixin?(class_name, type, module_name)
      @pristine.mixin?(class_name, type, module_name)
    end

    # Visibility the method has in plain Ruby, or nil when plain Ruby doesn't
    # define the class. inherited_from: [class name, method type] pairs the
    # class inherits the method from, nearest first. When plain Ruby has no
    # such method (a gem added it to Object), the class is compared with the
    # visibility it inherits now.
    def original_visibility(class_name, type, name, inherited_from: [])
      return nil unless @pristine.defines?(class_name)

      @pristine.visibility(class_name, type, name) ||
        inherited_from.lazy.filter_map { |origin| @pristine.visibility(*origin, name) }.first ||
        inherited_from.first&.then { |origin_class, origin_type| current_visibility(origin_class, origin_type, name) }
    end

    private

    def current_visibility(class_name, type, name)
      @snapshot.classes[class_name]&.method_visibilities&.fetch(type, {})&.[](name)
    end

    def method_actor_source(class_name, type, name, owner)
      method_actor_sources(class_name, type, name).find { |source| !owner.same_party?(source) }
    end

    def method_actor_sources(class_name, type, name)
      @snapshot.method_actors.fetch([class_name, type, name], []).map do |path|
        @attribution.source_for(path)
      end
    end

    def compute_owner(class_name)
      return plain_ruby_owner(class_name) if @pristine.defines?(class_name)

      defining_file_source(class_name) ||
        enclosing_namespace_owner(class_name) ||
        dominant_method_source(class_name) ||
        Source::NATIVE_EXTENSION
    end

    # Plain Ruby also boots libraries written in Ruby (RubyGems, did_you_mean...)
    # whose constants are created from C. Whoever wrote most of the class's
    # plain-Ruby methods owns it (Ruby wins ties), so the library's lazily
    # loaded files aren't patches of its own classes.
    def plain_ruby_owner(class_name)
      sources = @pristine.method_locations(class_name).map do |location|
        location ? @attribution.source_for(location.first) : Source::CORE
      end
      library = dominant(sources - [Source::CORE])
      return Source::CORE if library.nil? || sources.count(library) <= sources.count(Source::CORE)

      library
    end

    # Constants created from C (e.g. inside a native extension) report no file.
    def defining_file_source(class_name)
      path = @constant_locator.call(class_name)
      path && @attribution.source_for(path)
    end

    # JSON::Ext::Generator is created in C, but JSON is defined in Ruby.
    def enclosing_namespace_owner(class_name)
      namespace = class_name.rpartition("::").first
      namespace.empty? ? nil : owner_of(namespace)
    end

    def dominant_method_source(class_name)
      entry = @snapshot.classes[class_name]
      return nil if entry.nil?

      paths = (entry.instance_methods.values + entry.singleton_methods.values).compact.map(&:first)
      dominant(paths.map { |path| @attribution.source_for(path) })
    end

    def dominant(sources)
      sources.reject(&:unknown?).tally.max_by { |source, count| [count, source.key] }&.first
    end

    # Native code can't tell which library compiled it. On a class plain Ruby
    # already has, a new native method is somebody's extension (e.g. oj adding
    # Array#to_json); on any other class it is the owner's own native code.
    def native_method_source(class_name)
      owner = owner_of(class_name)
      owner.core? ? Source::NATIVE_EXTENSION : owner
    end
  end
end
