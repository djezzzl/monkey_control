# frozen_string_literal: true

module MonkeyControl
  # Remembers which code performed runtime mixin and method-definition
  # operations. Install it before application boot; operations made earlier or
  # directly by native code have no record and stay reportable.
  # @api private; see docs/api.md for the public API.
  module MixinRecorder
    NAME = Module.instance_method(:name)
    SINGLETON_CLASS_P = Module.instance_method(:singleton_class?)
    ATTACHED_OBJECT = Class.instance_method(:attached_object)
    SINGLETON_CLASS = Kernel.instance_method(:singleton_class)
    INSTANCE_METHOD = Module.instance_method(:instance_method)
    PREPEND = Module.instance_method(:prepend)

    # Include, prepend and extension hooks live on Module. Hooking extension
    # through extend_object avoids changing Kernel#extend's source as seen by
    # classes that alias inherited Object methods.
    module ModuleHooks
      def include(*modules)
        MixinRecorder.record(self, :ancestor, modules, caller_locations(1, 1))
        super
      end

      def prepend(*modules)
        MixinRecorder.record(self, :ancestor, modules, caller_locations(1, 1))
        super
      end

      def extend_object(target)
        MixinRecorder.record(target, :singleton_ancestor, [self], caller_locations(1, 1))
        super
      end

      def define_method(name, ...)
        MixinRecorder.record_method(self, :instance_method, name, caller_locations(1))
        super
      end

      def alias_method(name, ...)
        MixinRecorder.record_method(self, :instance_method, name, caller_locations(1))
        super
      end

      def method_added(name)
        location = INSTANCE_METHOD.bind_call(self, name).source_location
        MixinRecorder.record_method_callback(self, :instance_method, name, location, caller_locations(1, 32))
        super
      end

      def singleton_method_added(name)
        location = INSTANCE_METHOD.bind_call(SINGLETON_CLASS.bind_call(self), name).source_location
        MixinRecorder.record_method_callback(self, :singleton_method, name, location, caller_locations(1, 32))
        super
      end

      private :method_added, :singleton_method_added
    end

    HOOK_MODULES = [ModuleHooks].freeze

    @records = {}.compare_by_identity
    @method_records = {}.compare_by_identity
    @method_definition_records = {}.compare_by_identity
    @installed = false
    @installing = false

    class << self
      def install
        return if @installed

        @installing = true
        PREPEND.bind_call(Module, ModuleHooks)
        @installed = true
      ensure
        @installing = false
      end

      def installed?
        @installed
      end

      def record(target, type, modules, locations)
        return if @installing

        paths = first_path(locations)
        return if paths.nil?

        by_type = (@records[target] ||= {})
        modules.each do |mixin|
          actors = (by_type[[type, mixin]] ||= [])
          actors << paths unless actors.include?(paths)
        end
      end

      def record_method(target, type, name, locations)
        return if @installing

        path = first_path(locations)
        (@method_records[target] ||= {})[[type, name]] = [path] if path
      end

      # Some signature libraries redefine a just-defined method from
      # method_added. Keep the surrounding definition frames as actor evidence.
      def record_method_callback(target, type, name, method_location, locations)
        return if @installing
        return unless @method_records[target]&.key?([type, name])

        method_path = method_location&.first
        paths = locations.filter_map { |location| location.absolute_path || location.path }
          .reject { |candidate| candidate == method_path || candidate == __FILE__ }.uniq
        return if paths.empty?

        by_method = (@method_definition_records[target] ||= {})
        recorded = (by_method[[type, name]] ||= [])
        recorded.concat(paths - recorded)
      end

      def hook_module?(mod)
        HOOK_MODULES.any? { |hook| hook.equal?(mod) }
      end

      # [class name, mixin type, module name] => actor call-site paths.
      def actors(global_objects: {})
        @records.each_with_object({}) do |(target, by_type), result|
          target_name, singleton = target_identity(target, global_objects)
          next if target_name.nil?

          by_type.each do |(type, mixin), paths|
            mixin_name = NAME.bind_call(mixin) if Module === mixin
            next if mixin_name.nil? || mixin_name.empty?

            resolved_type = singleton ? :singleton_ancestor : type
            result[[target_name, resolved_type, mixin_name]] = [paths]
          end
        end.transform_values(&:flatten)
      end

      # [class name, method type, method name] => actor call-site paths.
      def method_actors(global_objects: {})
        recorded_method_actors(@method_records, global_objects)
      end

      def method_definition_actors(global_objects: {})
        recorded_method_actors(@method_definition_records, global_objects)
      end

      private

      def recorded_method_actors(records, global_objects)
        records.each_with_object({}) do |(target, by_method), result|
          target_name, singleton = target_identity(target, global_objects)
          next if target_name.nil?

          by_method.each do |(type, name), paths|
            resolved_type = singleton ? :singleton_method : type
            result[[target_name, resolved_type, name]] = paths.dup
          end
        end
      end

      def first_path(locations)
        location = locations.first
        location&.absolute_path || location&.path
      end

      def target_identity(target, global_objects)
        if Module === target
          return [NAME.bind_call(target), false] unless SINGLETON_CLASS_P.bind_call(target)

          attached = ATTACHED_OBJECT.bind_call(target)
          return [NAME.bind_call(attached), true] if Module === attached
          return [global_objects.key(target), true]
        end

        [global_objects.key(target), true]
      end
    end
  end
end
