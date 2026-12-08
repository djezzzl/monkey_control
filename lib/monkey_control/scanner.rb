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
    SUPERCLASS = Class.instance_method(:superclass)
    SINGLETON_CLASS = Kernel.instance_method(:singleton_class)

    def call
      classes = {}

      ObjectSpace.each_object(Module) do |mod|
        name = NAME.bind_call(mod)
        next if anonymous?(name)
        next if classes.key?(name)

        classes[name] = build_entry(mod, name)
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

      Snapshot::ClassEntry.new(
        name: name,
        ancestors: (own_mixins(mod, inherited_root(mod)) + own_mixins(singleton, inherited_singleton_root(mod))).uniq,
        instance_methods: methods_with_locations(mod, private: true),
        singleton_methods: methods_with_locations(singleton, private: false)
      )
    end

    # Names of modules included, prepended or extended into this very module.
    # Those arriving through a superclass belong to (and are checked on) that
    # class, and those arriving through another mixin belong to that mixin.
    def own_mixins(mod, parent)
      mixins = own_ancestors(mod, parent) - [mod]
      transitive = mixins.flat_map { |mixin| ANCESTORS.bind_call(mixin) - [mixin] }

      (mixins - transitive).filter_map { |mixin| NAME.bind_call(mixin) }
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
        h[name] = INSTANCE_METHOD.bind_call(mod, name).source_location
      rescue NameError => e
        raise if e.is_a?(NoMethodError)
        # Method removed between enumeration and lookup; skip.
      end
    end
  end
end
