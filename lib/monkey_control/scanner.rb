# frozen_string_literal: true

require_relative "snapshot"

module MonkeyControl
  class Scanner
    def call
      classes = {}

      ObjectSpace.each_object(Module) do |mod|
        name = mod.name
        next if name.nil? || name.empty?
        next if classes.key?(name)

        classes[name] = build_entry(mod)
      end

      Snapshot.new(classes: classes)
    end

    private

    def build_entry(mod)
      Snapshot::ClassEntry.new(
        name: mod.name,
        ancestors: ancestor_names(mod),
        instance_methods: methods_with_locations(mod, singleton: false),
        singleton_methods: methods_with_locations(mod, singleton: true)
      )
    end

    def ancestor_names(mod)
      mod.ancestors
        .reject { |a| a == mod }
        .map(&:name)
        .compact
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

