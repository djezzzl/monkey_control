# frozen_string_literal: true

module MonkeyControl
  class Snapshot
    ClassEntry = Data.define(:name, :ancestors, :instance_methods, :singleton_methods) do
      def initialize(name:, ancestors:, instance_methods:, singleton_methods:)
        super(
          name: name.freeze,
          ancestors: ancestors.freeze,
          instance_methods: instance_methods.freeze,
          singleton_methods: singleton_methods.freeze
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

