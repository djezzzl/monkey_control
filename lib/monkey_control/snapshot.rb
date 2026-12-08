# frozen_string_literal: true

module MonkeyControl
  class Snapshot
    # instance_methods / singleton_methods: the module's own methods.
    # anonymous_mixin_methods: [name, location] pairs of every method of nameless
    # modules included, prepended (:instance_method) or extended
    # (:singleton_method) into it, which can't be scanned on their own.
    ClassEntry = Data.define(:name, :ancestors, :instance_methods, :singleton_methods, :anonymous_mixin_methods) do
      def initialize(name:, ancestors:, instance_methods:, singleton_methods:, anonymous_mixin_methods: {})
        super(
          name: name.freeze,
          ancestors: ancestors.freeze,
          instance_methods: instance_methods.freeze,
          singleton_methods: singleton_methods.freeze,
          anonymous_mixin_methods: anonymous_mixin_methods.transform_values(&:freeze).freeze
        )
        freeze
      end
    end

    attr_reader :classes

    def initialize(classes:)
      @classes = classes.freeze
      freeze
    end
  end
end
