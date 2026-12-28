# frozen_string_literal: true

module MonkeyControl
  # Remembers which code performed runtime mixins and method definitions, so an
  # owner's own integrations are not reported as patches. Install it before
  # application boot; operations made earlier, directly by native code, or
  # hidden by a method_added override that never calls super have no record
  # and stay reportable.
  #
  # It only observes: it wraps include, prepend and extend_object, and reads
  # the call stack from method_added callbacks. define_method, alias_method and
  # def are left untouched so their visibility and module_function behavior
  # stay exactly Ruby's.
  # @api private; see docs/api.md for the public API.
  module MixinRecorder
    NAME = Module.instance_method(:name)
    SINGLETON_CLASS_P = Module.instance_method(:singleton_class?)
    ATTACHED_OBJECT = Class.instance_method(:attached_object)
    PREPEND = Module.instance_method(:prepend)

    METHOD_HOOKS = %w[method_added singleton_method_added].freeze
    # Overrides of these methods forward to super; the code calling them is the actor.
    INCLUDE_LABELS = %w[include].freeze
    PREPEND_LABELS = %w[prepend].freeze
    EXTEND_LABELS = %w[extend_object extend].freeze
    # A copied method keeps its original location, so it is credited to the
    # code that copied it, but only through these explicit calls: the alias
    # keyword looks like def on the stack, module_function copies are
    # visibility changes, and methods a native extension defines while being
    # required would otherwise be credited to whoever required it.
    COPY_LABELS = %w[alias_method define_method define_singleton_method].freeze
    MIXIN_STACK_DEPTH = 8
    # Deep enough for a signature library's redefinition nested in the
    # method_added dispatch of the declaration (Sorbet needs about 12 frames).
    METHOD_STACK_DEPTH = 32

    module ModuleHooks
      def include(*modules)
        result = super
        MixinRecorder.record_mixin(self, modules, caller_locations(1, MIXIN_STACK_DEPTH), INCLUDE_LABELS)
        result
      end

      def prepend(*modules)
        result = super
        MixinRecorder.record_mixin(self, modules, caller_locations(1, MIXIN_STACK_DEPTH), PREPEND_LABELS)
        result
      end

      private

      def extend_object(object)
        result = super
        MixinRecorder.record_extension(object, self, caller_locations(1, MIXIN_STACK_DEPTH))
        result
      end

      # Only the immediate caller is read up front; deeper frames are needed
      # only when another method_added hook runs first.
      def method_added(name)
        MixinRecorder.record_method(self, :instance_method, name, caller_locations(1, 1).first)
        super
      end

      def singleton_method_added(name)
        unless SINGLETON_CLASS_P.bind_call(self)
          MixinRecorder.record_method(self, :singleton_method, name, caller_locations(1, 1).first)
        end
        super
      end
    end

    # The current definition of a method: its actor (path, line), whether the
    # actor copied it (copy), the
    # method_added dispatch it was made from (dispatch, until the declaration
    # it wraps is confirmed), the confirmed declaration site of the method it
    # wraps (declaration), and every actor since that declaration (wrappers).
    Definition = Struct.new(:path, :line, :copy, :dispatch, :declaration, :wrappers)

    @mixins = {ancestor: {}.compare_by_identity, singleton_ancestor: {}.compare_by_identity}
    @methods = {instance_method: {}.compare_by_identity, singleton_method: {}.compare_by_identity}
    @installed = false

    class << self
      def install
        return if @installed

        PREPEND.bind_call(Module, ModuleHooks)
        @installed = true
      end

      def installed?
        @installed
      end

      def hook_module?(mod)
        ModuleHooks.equal?(mod)
      end

      def record_mixin(target, modules, locations, labels)
        if SINGLETON_CLASS_P.bind_call(target)
          store_mixins(:singleton_ancestor, ATTACHED_OBJECT.bind_call(target), modules, locations, labels)
        else
          store_mixins(:ancestor, target, modules, locations, labels)
        end
      end

      def record_extension(object, mod, locations)
        store_mixins(:singleton_ancestor, object, [mod], locations, EXTEND_LABELS)
      end

      # Only copies and definitions seen through another method_added hook can
      # carry evidence; any other definition just clears the earlier one.
      def record_method(target, type, name, frame)
        label = frame&.base_label
        if METHOD_HOOKS.include?(label)
          # Another method_added hook ran first: skip it to reach the actor and
          # look for an enclosing method_added dispatch it was made from.
          frames = caller_locations(3, METHOD_STACK_DEPTH)
          actor_index = frames.index { |location| !method_hook?(location) }
          actor = actor_index && frames[actor_index]
          dispatch = actor && dispatch_site(frames.drop(actor_index + 1))
        elsif COPY_LABELS.include?(label)
          actor = frame
        end

        if actor
          by_name = (@methods[type][target] ||= {})
          by_name[name] = next_definition(by_name[name], actor, dispatch)
        else
          @methods[type][target]&.delete(name)
        end
      end

      # [class name, mixin type, module name] => actor paths.
      def mixin_actors(global_objects: {})
        labels = {}.compare_by_identity
        global_objects.each { |label, object| labels[object] ||= label }
        @mixins.each_with_object({}) do |(type, by_target), result|
          by_target.each do |target, by_mixin|
            target_name = (Module === target) ? module_name(target) : labels[target]
            next unless target_name

            by_mixin.each do |mixin, paths|
              mixin_name = module_name(mixin)
              next unless mixin_name

              merged = (result[[target_name, type, mixin_name]] ||= [])
              merged.concat(paths - merged)
            end
          end
        end
      end

      # [class name, method type, method name] => {path:, copy:, declaration:, wrappers:}
      # of current definitions that are copies or wrap a declaration. Two
      # modules sharing a name give no evidence.
      def method_actors
        conflicts = {}
        @methods.each_with_object({}) do |(type, by_target), result|
          by_target.each do |target, by_name|
            target_name = module_name(target)
            next unless target_name

            by_name.each do |name, definition|
              next unless definition.copy || definition.declaration

              key = [target_name, type, name]
              next if conflicts[key]

              if result.key?(key)
                conflicts[key] = true
                result.delete(key)
                next
              end
              result[key] = {path: definition.path, copy: definition.copy,
                             declaration: definition.declaration, wrappers: definition.wrappers}
            end
          end
        end
      end

      private

      def store_mixins(type, target, modules, locations, labels)
        actor = locations.find { |location| !labels.include?(location.base_label) }
        return unless actor

        path = path_of(actor)
        by_mixin = (@mixins[type][target] ||= {}.compare_by_identity)
        modules.each do |mixin|
          paths = (by_mixin[mixin] ||= [])
          paths << path unless paths.include?(path)
        end
      end

      def method_hook?(location)
        METHOD_HOOKS.include?(location.base_label)
      end

      # The frame that triggered the nearest enclosing method_added dispatch.
      def dispatch_site(frames)
        hook = frames.index { |location| method_hook?(location) }
        return nil unless hook

        site = frames.drop(hook).find { |location| !method_hook?(location) }
        site && [path_of(site), site.lineno]
      end

      # Evidence belongs to the current definition. A wrapper made from the
      # method_added dispatch of a declaration keeps that declaration, in
      # whichever order the two callbacks arrive; later redefinitions keep it
      # only as part of the wrapper chain the policy then has to agree with.
      def next_definition(current, actor, dispatch)
        path = path_of(actor)
        line = actor.lineno
        copy = COPY_LABELS.include?(actor.base_label)
        if current&.dispatch == [path, line] && current.declaration.nil?
          # The declaration's own callback arrived after its wrapper's.
          current.declaration = path
          current.dispatch = nil
          return current
        end

        if dispatch
          if current && current.dispatch.nil? && current.declaration.nil? && dispatch == [current.path, current.line]
            return Definition.new(path, line, copy, nil, current.path, [path])
          end

          return Definition.new(path, line, copy, dispatch, nil, [path])
        end
        return Definition.new(path, line, copy, nil, current.declaration, current.wrappers + [path]) if current&.declaration

        Definition.new(path, line, copy, nil, nil, [path])
      end

      def path_of(location)
        -(location.absolute_path || location.path)
      end

      def module_name(mod)
        return nil if SINGLETON_CLASS_P.bind_call(mod)

        name = NAME.bind_call(mod)
        name unless name.nil? || name.empty? || name.start_with?("#<")
      end
    end
  end
end
