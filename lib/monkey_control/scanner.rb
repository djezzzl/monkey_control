# frozen_string_literal: true

require_relative "snapshot"

module MonkeyControl
  class Scanner
    # Reflect through Ruby's own implementations: any loaded class may redefine
    # `name`, `method`, `ancestors`... for its own purposes.
    NAME = Module.instance_method(:name)
    ANCESTORS = Module.instance_method(:ancestors)
    INSTANCE_METHOD = Module.instance_method(:instance_method)
    INSTANCE_METHODS = Module.instance_method(:instance_methods)
    PRIVATE_INSTANCE_METHODS = Module.instance_method(:private_instance_methods)
    UNDEFINED_INSTANCE_METHODS = Module.instance_method(:undefined_instance_methods)
    METHOD_DEFINED = Module.instance_method(:method_defined?)
    PRIVATE_METHOD_DEFINED = Module.instance_method(:private_method_defined?)
    SINGLETON_CLASS_P = Module.instance_method(:singleton_class?)
    ATTACHED_OBJECT = Class.instance_method(:attached_object)
    SUPERCLASS = Class.instance_method(:superclass)
    SINGLETON_CLASS = Kernel.instance_method(:singleton_class)
    CLASS = Kernel.instance_method(:class)

    # Objects plain Ruby exposes globally, whose singleton classes are
    # anonymous and so invisible to the module scan. Each is reported under a
    # fixed label: `def ENV.foo` shows up as ENV.foo. Labels are constant
    # names or "main", so they never clash with a named module. $stdin,
    # $stdout and $stderr are these same STD* objects unless reassigned.
    # standard:disable Style/GlobalStdStream
    GLOBAL_OBJECTS = {
      "main" => -> { TOPLEVEL_BINDING.receiver },
      "ENV" => -> { ::ENV },
      "ARGF" => -> { ::ARGF },
      "ARGV" => -> { ::ARGV },
      "STDIN" => -> { ::STDIN },
      "STDOUT" => -> { ::STDOUT },
      "STDERR" => -> { ::STDERR }
    }.freeze
    # standard:enable Style/GlobalStdStream

    def initialize(global_objects: GLOBAL_OBJECTS)
      @global_objects = global_objects
    end

    def call
      classes = {}
      @method_owners = {}.compare_by_identity

      ObjectSpace.each_object(Module) do |mod|
        name = NAME.bind_call(mod)
        next if anonymous?(name)
        next if classes.key?(name)

        classes[name] = build_entry(mod, name)
      end
      @global_objects.each do |label, object|
        classes[label] ||= build_global_entry(object.call, label)
      end

      Snapshot.new(classes: classes)
    end

    private

    # Modules nested in an anonymous one get a temporary "#<Class:0x...>::Name".
    def anonymous?(name)
      name.nil? || name.empty? || name.start_with?("#<")
    end

    def build_entry(mod, name)
      singleton = SINGLETON_CLASS.bind_call(mod)
      instance_mixins = own_mixins(mod, inherited_root(mod))
      singleton_mixins = own_mixins(singleton, inherited_singleton_root(mod))

      Snapshot::ClassEntry.new(
        name: name,
        ancestors: named(instance_mixins).uniq,
        singleton_ancestors: named(singleton_mixins).uniq,
        instance_methods: methods_with_locations(mod, private: true),
        singleton_methods: methods_with_locations(singleton, private: true),
        anonymous_mixin_methods: {
          instance_method: mixin_methods(anonymous(instance_mixins), private: true),
          singleton_method: mixin_methods(anonymous(singleton_mixins), private: true)
        },
        undefined_methods: {
          instance_method: hiding_undefinitions(mod),
          singleton_method: hiding_undefinitions(singleton)
        },
        resolution_order: {
          instance_method: resolution_order(mod),
          singleton_method: resolution_order(singleton)
        }
      )
    end

    # Only the object's singleton class is its own; its class is scanned as a
    # module in its own right.
    def build_global_entry(object, label)
      singleton = SINGLETON_CLASS.bind_call(object)
      mixins = own_mixins(singleton, CLASS.bind_call(object))

      Snapshot::ClassEntry.new(
        name: label,
        ancestors: [],
        singleton_ancestors: named(mixins).uniq,
        instance_methods: {},
        singleton_methods: methods_with_locations(singleton, private: true),
        anonymous_mixin_methods: {singleton_method: mixin_methods(anonymous(mixins), private: true)},
        undefined_methods: {singleton_method: hiding_undefinitions(singleton)},
        # The anonymous singleton class is known by its label.
        resolution_order: {singleton_method: [[label, :singleton_method].freeze] + resolution_order(singleton)}
      )
    end

    # Modules included, prepended or extended into this very module. Those
    # arriving through a superclass belong to (and are checked on) that class,
    # and those arriving through a named mixin belong to that mixin. Anonymous
    # mixins can't be checked on their own, so what they bring in stays here.
    def own_mixins(mod, parent)
      chain = own_ancestors(mod, parent)
      host = chain.index(mod)
      # Prepended and included sides are pruned apart: a module can be both
      # included through another mixin and prepended directly.
      direct_mixins(chain.first(host)) + direct_mixins(chain.drop(host + 1))
    end

    def direct_mixins(mixins)
      transitive = (mixins - anonymous(mixins)).flat_map { |mixin| ANCESTORS.bind_call(mixin) - [mixin] }
      mixins - transitive
    end

    def named(mixins)
      mixins.filter_map { |mixin| NAME.bind_call(mixin) unless anonymous?(NAME.bind_call(mixin)) }
    end

    def anonymous(mixins)
      mixins.select { |mixin| anonymous?(NAME.bind_call(mixin)) }
    end

    # Every definition counts, not only the first by name: one shadowed by an
    # earlier mixin may still run through super.
    def mixin_methods(mixins, private:)
      mixins.flat_map { |mixin| methods_with_locations(mixin, private: private).to_a }
    end

    # A chain always ends with its parent's full chain (superclass, or
    # Module/Class for singletons); what precedes it is its own. Cutting by
    # length rather than subtracting keeps a module prepended here that the
    # superclass also includes.
    def own_ancestors(mod, parent)
      ancestors = ANCESTORS.bind_call(mod)
      return ancestors if parent.nil?

      ancestors.first(ancestors.length - ANCESTORS.bind_call(parent).length)
    end

    def inherited_root(mod)
      SUPERCLASS.bind_call(mod) if Class === mod
    end

    def inherited_singleton_root(mod)
      return Module unless Class === mod

      superclass = SUPERCLASS.bind_call(mod)
      superclass ? SINGLETON_CLASS.bind_call(superclass) : Class
    end

    def methods_with_locations(mod, private:)
      names = INSTANCE_METHODS.bind_call(mod, false)
      names += PRIVATE_INSTANCE_METHODS.bind_call(mod, false) if private

      names.each_with_object({}) do |name, h|
        h[name] = own_definition(mod, name)&.source_location
      rescue NameError => e
        raise if e.is_a?(NoMethodError)
        # Method removed between enumeration and lookup; skip.
      end
    end

    # Undefined names that hide a definition further up the ancestry. Undefining
    # the module's own helper with nothing behind it takes nothing away.
    def hiding_undefinitions(mod)
      names = UNDEFINED_INSTANCE_METHODS.bind_call(mod)
      return names if names.empty?

      inherited = ANCESTORS.bind_call(mod).drop_while { |ancestor| !ancestor.equal?(mod) }.drop(1)
      names.select do |name|
        inherited.any? do |ancestor|
          METHOD_DEFINED.bind_call(ancestor, name, false) || PRIVATE_METHOD_DEFINED.bind_call(ancestor, name, false)
        end
      end
    end

    # Named ancestors a method call on the module walks through, nearest first.
    def resolution_order(mod)
      ANCESTORS.bind_call(mod).filter_map { |ancestor| method_owner(ancestor) }
    end

    # How a snapshot refers to an ancestor's methods: a singleton class holds
    # the singleton methods of the module it is attached to.
    def method_owner(ancestor)
      @method_owners.fetch(ancestor) do
        owner, type = SINGLETON_CLASS_P.bind_call(ancestor) ? [ATTACHED_OBJECT.bind_call(ancestor), :singleton_method] : [ancestor, :instance_method]
        name = NAME.bind_call(owner) if Module === owner
        @method_owners[ancestor] = anonymous?(name) ? nil : [name, type].freeze
      end
    end

    # instance_method resolves through prepended modules; walk past them to the
    # module's own definition.
    def own_definition(mod, name)
      method = INSTANCE_METHOD.bind_call(mod, name)
      method = method.super_method until method.nil? || method.owner.equal?(mod)
      method
    end
  end
end
