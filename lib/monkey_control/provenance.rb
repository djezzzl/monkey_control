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

    # A method belongs to whoever wrote the code at its location, except where
    # the recorder saw who made its current definition (recorded: false for
    # methods of anonymous mixins, which it cannot key):
    # - a wrapper the wrapping library made from the method_added dispatch of
    #   the method's declaration (a Sorbet `sig`), or later rewrapped or
    #   restored, belongs to the declarer;
    # - a native method on a core class that Ruby code copied (alias_method,
    #   define_method) belongs to the copier rather than to an unnamed native
    #   extension.
    # A copied Ruby method keeps its location: the copier is often a shared
    # helper acting for the owner (class_attribute), not the decision maker.
    def method_source(class_name, type, name, location, recorded: true)
      return owner_of(class_name) if @pristine.method?(class_name, type, name, location)

      actor = recorded ? @snapshot.method_actors[[class_name, type, name]] : nil
      unless location
        source = native_method_source(class_name)
        copier = actor&.copy && actor_source(actor.path)
        return (source.native_extension? && copier) || source
      end

      source = @attribution.source_for(location.first)
      declaration_source(actor, source) || source
    end

    # Owner-made only when every recorded call site belongs to the owner.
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

    # The declarer of a wrapped method, when the wrapper and every later
    # redefinition came from one library, and the code is that library's
    # wrapper or the declared method it restored.
    def declaration_source(actor, source)
      return nil if actor&.declaration.nil?

      wrappers = actor.wrappers.map { |path| @attribution.source_for(path) }.uniq
      return nil unless wrappers.one? && !wrappers.first.unknown?

      declarer = actor_source(actor.declaration)
      declarer if declarer && (source.same_party?(wrappers.first) || source.same_party?(declarer))
    end

    # A single recorded frame names the actor. Ruby's own <internal:...>
    # frames can run a foreign proc, so they never count as one.
    def actor_source(path)
      source = @attribution.source_for(path)
      source unless source.unknown? || source.core?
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
