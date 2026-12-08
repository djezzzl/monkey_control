# frozen_string_literal: true

require_relative "snapshot"

module MonkeyControl
  class Scanner
    def call
      classes = {}

      ObjectSpace.each_object(Module) do |mod|
        name = mod.name
        next if anonymous?(name)
        next if classes.key?(name)

        classes[name] = build_entry(mod)
      end

      Snapshot.new(classes: classes)
    end

    private

    # Modules nested in an anonymous one get a temporary "#<Class:0x...>::Name".
    def anonymous?(name)
      name.nil? || name.empty? || name.start_with?("#<")
    end

    def build_entry(mod)
      Snapshot::ClassEntry.new(
        name: mod.name,
        ancestors: own_mixin_names(mod),
        instance_methods: methods_with_locations(mod, singleton: false),
        singleton_methods: methods_with_locations(mod, singleton: true)
      )
    end

    # Modules included, prepended or extended into this very module. Those
    # arriving through a superclass belong to (and are checked on) that class,
    # and those arriving through another mixin belong to that mixin.
    def own_mixin_names(mod)
      mixins = own_ancestors(mod.ancestors, inherited_root(mod)) +
        own_ancestors(mod.singleton_class.ancestors, inherited_singleton_root(mod))
      mixins -= [mod, mod.singleton_class]
      transitive = mixins.flat_map { |mixin| mixin.ancestors - [mixin] }

      (mixins - transitive).filter_map(&:name).uniq
    end

    # A chain always ends with its parent's full chain (superclass, or
    # Module/Class for singletons); what precedes it is its own. Cutting by
    # length rather than subtracting keeps a module prepended here that the
    # superclass also includes.
    def own_ancestors(ancestors, parent)
      return ancestors if parent.nil?

      ancestors.first(ancestors.length - parent.ancestors.length)
    end

    def inherited_root(mod)
      mod.superclass if mod.is_a?(Class)
    end

    def inherited_singleton_root(mod)
      return Module unless mod.is_a?(Class)

      mod.superclass ? mod.superclass.singleton_class : Class
    end

    def methods_with_locations(mod, singleton:)
      method_names = if singleton
        mod.methods(false)
      else
        mod.instance_methods(false) + mod.private_instance_methods(false)
      end

      method_names.each_with_object({}) do |name, h|
        method_obj = singleton ? mod.method(name) : mod.instance_method(name)
        h[name] = method_obj.source_location
      rescue NameError
        # Method removed between enumeration and lookup; skip.
      end
    end
  end
end
