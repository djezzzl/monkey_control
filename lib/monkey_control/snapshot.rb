# frozen_string_literal: true

module MonkeyControl
  # @api private; see docs/api.md for the public API.
  class Snapshot
    # ancestors / singleton_ancestors: named modules included or prepended /
    # extended into this very module.
    # instance_methods / singleton_methods: the module's own methods.
    # anonymous_mixin_methods: [name, location] pairs of every method of nameless
    # modules included, prepended (:instance_method) or extended
    # (:singleton_method) into it, which can't be scanned on their own.
    # undefined_methods: names undefined (undef_method, undef) in the module
    # itself (:instance_method) or its singleton class (:singleton_method) that
    # hide a definition further up its ancestry.
    # resolution_order: named ancestors that method lookup on the module
    # (:instance_method) or its singleton class (:singleton_method) walks,
    # nearest first, as [module name, :instance_method or :singleton_method]
    # pairs naming where those methods live in the snapshot.
    # method_visibilities: method type => {own method name => visibility}.
    # visibility_overrides: method type => {name => [[class name, method type], ...]}
    # for own entries that only change the visibility of an inherited method
    # (`private :frozen?` in String), listing where it is inherited from,
    # nearest first down to its definition. They define no code, so they are
    # not among the module's own methods.
    ClassEntry = Data.define(:name, :ancestors, :singleton_ancestors, :instance_methods, :singleton_methods, :anonymous_mixin_methods, :undefined_methods, :resolution_order, :method_visibilities, :visibility_overrides) do
      def initialize(name:, ancestors:, instance_methods:, singleton_methods:, singleton_ancestors: [], anonymous_mixin_methods: {}, undefined_methods: {}, resolution_order: {}, method_visibilities: {}, visibility_overrides: {})
        super(
          name: name.freeze,
          ancestors: ancestors.freeze,
          singleton_ancestors: singleton_ancestors.freeze,
          instance_methods: instance_methods.freeze,
          singleton_methods: singleton_methods.freeze,
          anonymous_mixin_methods: anonymous_mixin_methods.transform_values(&:freeze).freeze,
          undefined_methods: undefined_methods.transform_values(&:freeze).freeze,
          resolution_order: resolution_order.transform_values(&:freeze).freeze,
          method_visibilities: method_visibilities.transform_values(&:freeze).freeze,
          visibility_overrides: visibility_overrides.transform_values(&:freeze).freeze
        )
        freeze
      end
    end

    attr_reader :classes, :mixin_actors, :method_actors, :method_definition_actors

    def initialize(classes:, mixin_actors: {}, method_actors: {}, method_definition_actors: {})
      @classes = classes.freeze
      @mixin_actors = immutable_actors(mixin_actors)
      @method_actors = immutable_actors(method_actors)
      @method_definition_actors = immutable_actors(method_definition_actors)
      freeze
    end

    private

    def immutable_actors(actors)
      actors.each_with_object({}) do |(identity, paths), result|
        result[identity.map { |part| part.is_a?(String) ? part.dup.freeze : part }.freeze] =
          paths.map { |path| path.dup.freeze }.freeze
      end.freeze
    end
  end
end
