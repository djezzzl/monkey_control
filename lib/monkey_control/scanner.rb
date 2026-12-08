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
      instance_mixins = own_mixins(mod, inherited_root(mod))
      singleton_mixins = own_mixins(singleton, inherited_singleton_root(mod))

      Snapshot::ClassEntry.new(
        name: name,
        ancestors: (named(instance_mixins) + named(singleton_mixins)).uniq,
        instance_methods: methods_with_locations(mod, private: true),
        singleton_methods: methods_with_locations(singleton, private: false),
        anonymous_mixin_methods: {
          instance_method: mixin_methods(anonymous(instance_mixins), private: true),
          singleton_method: mixin_methods(anonymous(singleton_mixins), private: false)
        }
      )
    end

    # Modules included, prepended or extended into this very module. Those
    # arriving through a superclass belong to (and are checked on) that class,
    # and those arriving through a named mixin belong to that mixin. Anonymous
    # mixins can't be checked on their own, so what they bring in stays here.
    def own_mixins(mod, parent)
      mixins = own_ancestors(mod, parent) - [mod]
      transitive = (mixins - anonymous(mixins)).flat_map { |mixin| ANCESTORS.bind_call(mixin) - [mixin] }

      mixins - transitive
    end

    def named(mixins)
      mixins.filter_map { |mixin| NAME.bind_call(mixin) unless anonymous?(NAME.bind_call(mixin)) }
    end

    def anonymous(mixins)
      mixins.select { |mixin| anonymous?(NAME.bind_call(mixin)) }
    end

    # Earlier mixins in the chain win, as they do at call time.
    def mixin_methods(mixins, private:)
      mixins.reverse.map { |mixin| methods_with_locations(mixin, private: private) }.reduce({}, :merge)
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

    # instance_method resolves through prepended modules; walk past them to the
    # module's own definition.
    def own_definition(mod, name)
      method = INSTANCE_METHOD.bind_call(mod, name)
      method = method.super_method until method.nil? || method.owner.equal?(mod)
      method
    end
  end
end
