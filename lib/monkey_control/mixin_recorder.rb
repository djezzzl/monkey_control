# frozen_string_literal: true

module MonkeyControl
  # Remembers which code performed runtime mixins (include, prepend, extend),
  # so an owner's own integrations are not reported as patches. Install it
  # before application boot; mixins made earlier or directly by native code
  # have no record and stay reportable.
  #
  # It only observes: each hook calls the original and returns its result.
  # @api private; see docs/api.md for the public API.
  module MixinRecorder
    NAME = Module.instance_method(:name)
    SINGLETON_CLASS_P = Module.instance_method(:singleton_class?)
    ATTACHED_OBJECT = Class.instance_method(:attached_object)
    ID = BasicObject.instance_method(:__id__)
    ANCESTORS = Module.instance_method(:ancestors)
    IS_A = Module.instance_method(:===)
    SUPERCLASS = Class.instance_method(:superclass)
    SINGLETON_CLASS = Kernel.instance_method(:singleton_class)
    # Records live in the main Ractor; mixins elsewhere go unrecorded
    # rather than failing on the recorder's state.
    MAIN_RACTOR = Ractor.current

    MIXIN_STACK_DEPTH = 16
    BODY_LABEL = /\A<(?:(?:class|module):.+|top \(required\)|main)>\z/
    # Stands for frames past MIXIN_STACK_DEPTH; it attributes to no source.
    UNKNOWN_PATH = "(unknown)"
    ORIGINALS = {
      include: :__monkey_control_original_include,
      prepend: :__monkey_control_original_prepend,
      extend_object: :__monkey_control_original_extend_object
    }.freeze

    # Module's own include, prepend and extend_object while installed, alias
    # chain style: the originals stay as private aliases. A prepended hook
    # would be captured by an application's later alias chain around these
    # methods, so super could never reach the right link; as Module's own
    # methods, later alias chains and prepends compose as in plain Ruby.
    # (The private aliases are the only methods called on the receiver.)
    module ModuleHooks
      # Records in ensure: a raising callback can follow the insertion.
      def include(*modules)
        before = MixinRecorder.ancestry(self)
        __monkey_control_original_include(*modules)
      ensure
        MixinRecorder.record_mixin(self, modules, before, :included, MixinRecorder.callers(MIXIN_STACK_DEPTH))
      end

      # Records in ensure: a raising callback can follow the insertion.
      def prepend(*modules)
        before = MixinRecorder.ancestry(self)
        __monkey_control_original_prepend(*modules)
      ensure
        MixinRecorder.record_mixin(self, modules, before, :prepended, MixinRecorder.callers(MIXIN_STACK_DEPTH))
      end

      def extend_object(object)
        return __monkey_control_original_extend_object(object) unless MixinRecorder.extension_recorded?(object)

        begin
          before = MixinRecorder.ancestry(object, singleton: true)
          __monkey_control_original_extend_object(object)
        ensure
          MixinRecorder.record_extension(object, self, before, MixinRecorder.callers(MIXIN_STACK_DEPTH))
        end
      end
    end

    # Records are keyed by object id (identity, never reused, and calling no
    # method of the module) and hold no reference to modules, so recording for
    # a whole test suite does not keep temporary classes alive. A weak id map
    # finds mixins again and lets records of collected targets be swept.
    # Other objects are recorded only when they are scanned global objects.
    SWEEP_INTERVAL = 10_000

    # Module id => occurrences before the target in its own ancestors
    # (prepended) and after it (included).
    Ancestry = Struct.new(:prepended, :included) do
      def total(id) = prepended[id] + included[id]
    end

    @mixins = {ancestor: {}, singleton_ancestor: {}}
    # How many occurrences recorded calls added, by the same keys.
    @counts = {ancestor: {}, singleton_ancestor: {}}
    @modules = ObjectSpace::WeakMap.new
    @recorded = 0
    @global_objects = {}.compare_by_identity
    @installed = false
    @install_lock = Thread::Mutex.new
    @failed = false

    class << self
      # Serialized: a second wrapping would save the first wrapper as the
      # original and recurse. Wrappers already in Module (another copy of
      # this code) count as installed.
      def install
        @install_lock.synchronize { install_once }
      end

      def installed?
        @installed
      end

      private def install_once
        return if @installed
        return @installed = true if Module.private_method_defined?(ORIGINALS.fetch(:include), false)

        require_relative "scanner"
        Scanner::GLOBAL_OBJECTS.each_value { |object| @global_objects[object.call] = true }
        ORIGINALS.each do |name, original|
          visibility = if Module.private_method_defined?(name, false)
            :private
          elsif Module.protected_method_defined?(name, false)
            :protected
          else
            :public
          end
          # Module's own definition, beneath any module prepended to Module
          # (whose super must reach the wrapper, not loop back into itself).
          definition = Module.instance_method(name)
          definition = definition.super_method until definition.owner.equal?(Module)
          Module.send(:define_method, original, definition)
          Module.send(:private, original)
          Module.send(:define_method, name, ModuleHooks.instance_method(name))
          Module.send(visibility, name)
        end
        @installed = true
      end

      # The aliases install adds to Module, which are not the application's.
      def own_method?(mod, name)
        Module.equal?(mod) && ORIGINALS.value?(name)
      end

      # Where Module's method was defined before install replaced it with a
      # hook found at `location`; the scan reports that instead.
      def original_location(mod, name, location)
        return location unless Module.equal?(mod) && ORIGINALS.key?(name) && location&.first == __FILE__

        Module.instance_method(ORIGINALS.fetch(name)).source_location
      end

      # The frames above the calling hook. Captured here rather than in the hook
      # so a module's own caller_locations is never invoked.
      def callers(depth) = caller_locations(2, depth)

      # Checked before reading the stack: other objects are never recorded.
      def extension_recorded?(object)
        recording? && (IS_A.bind_call(Module, object) || @global_objects.key?(object))
      end

      # How often each module (by id) appears on either side of the target in
      # its own part of its ancestors, so what a call added is told apart. A
      # class's superclass ancestors are the tail; cut by length, as they can
      # start with a module the target prepends too.
      def ancestry(target, singleton: false)
        return nil unless recording?

        target = SINGLETON_CLASS.bind_call(target) if singleton
        ancestors = ANCESTORS.bind_call(target)
        superclass = IS_A.bind_call(Class, target) && SUPERCLASS.bind_call(target)
        ancestors = ancestors.first(ancestors.length - ANCESTORS.bind_call(superclass).length) if superclass
        target_id = ID.bind_call(target)
        result = Ancestry.new(Hash.new(0), Hash.new(0))
        side = result.prepended
        ancestors.each do |mod|
          id = ID.bind_call(mod)
          if id == target_id && side.equal?(result.prepended)
            side = result.included
          else
            side[id] += 1
          end
        end
        result
      rescue
        fail_closed
        nil
      end

      def record_mixin(target, modules, before, side, locations)
        return unless recording? && before

        # A failed call (recorded from ensure) may have been given anything.
        modules = modules.select { |mixin| IS_A.bind_call(Module, mixin) }
        after = ancestry(target)
        if SINGLETON_CLASS_P.bind_call(target)
          store_mixins(:singleton_ancestor, ATTACHED_OBJECT.bind_call(target), modules, before, after, side, locations)
        else
          store_mixins(:ancestor, target, modules, before, after, side, locations)
        end
      rescue
        fail_closed
      end

      def record_extension(object, mod, before, locations)
        return unless recording? && before

        after = ancestry(object, singleton: true)
        store_mixins(:singleton_ancestor, object, [mod], before, after, :included, locations)
      rescue
        fail_closed
      end

      # [class name, mixin type, module name] => actor paths.
      def mixin_actors(global_objects: {})
        result = {}
        return result if @failed

        mark_unrecorded_occurrences
        names = named_modules
        names.each do |name, mods|
          next unless mods.one?

          @mixins.each { |type, by_target| merge_mixins(result, names, name, type, by_target[ID.bind_call(mods.first)]) }
        end
        global_objects.each do |label, object|
          merge_mixins(result, names, label, :singleton_ancestor, @mixins[:singleton_ancestor][ID.bind_call(object)])
        end
        result
      end

      private

      def recording?
        Ractor.current.equal?(MAIN_RACTOR) && !@failed
      end

      # Partial records could hide a foreign call, so a failure inside a hook
      # drops all evidence instead of surfacing in the application's code.
      def fail_closed
        @failed = true
        @mixins.each_value(&:clear)
        @counts.each_value(&:clear)
      end

      # A mixin call made from a helper (a `plugin` method) is the choice of
      # whoever called that helper, and an include override can add modules of
      # its own, so the actor is every frame from the hook up to the nearest
      # class, module or file body.
      #
      # A call that added nothing is no evidence: the module came from a call
      # the recorder may not have seen (before install, from native code, or
      # through append_features), so an unrecorded one gets an unknown actor.
      def store_mixins(type, target, modules, before, after, side, frames)
        return unless after
        return unless IS_A.bind_call(Module, target) || @global_objects.key?(target)

        # The recorder's own hook frames, and the C frames they call, carry this
        # file's path whenever a mixin runs inside another mixin's callback.
        frames = frames.reject { |location| location.path == __FILE__ }
        body = frames.index { |location| body_frame?(location) }
        actors = (body ? frames.first(body + 1) : frames).map { |location| path_of(location) }.uniq
        actors << UNKNOWN_PATH unless body

        target_id = track(target)
        by_mixin = (@mixins[type][target_id] ||= {})
        counts = (@counts[type][target_id] ||= Hash.new(0))
        modules.uniq { |mixin| ID.bind_call(mixin) }.each do |mixin|
          id = track(mixin)
          paths = (by_mixin[id] ||= [])
          # Occurrences already there beyond those recorded calls left have an
          # unknown maker. A call adds at most one copy itself, on its own side
          # of the target; others came from code bypassing the hooks (a
          # callback calling prepend_features). A call that added nothing to an
          # absent module leaves nothing to attribute.
          own = after[side][id] - before[side][id]
          other = after.total(id) - before.total(id) - own
          unrecorded = before.total(id) > counts[id] || own > 1 || other > 0
          paths << UNKNOWN_PATH if unrecorded && !paths.include?(UNKNOWN_PATH)
          next unless own > 0

          paths.concat(actors - paths)
          # The count after the call, so a module added by a nested recorded
          # call, or listed twice, is not counted twice.
          counts[id] = after.total(id)
        end
      end

      # append_features and prepend_features can be called directly, inserting
      # a module without the hooks, so occurrences beyond those recorded calls
      # added have an unknown maker.
      def mark_unrecorded_occurrences
        @counts.to_a.each do |type, by_target|
          by_target.to_a.each do |target_id, counts|
            target = @modules[target_id]
            # A failed ancestry read has already dropped all evidence.
            current = target && ancestry(target, singleton: type == :singleton_ancestor)
            next unless current

            counts.each do |id, count|
              paths = @mixins[type][target_id][id]
              paths << UNKNOWN_PATH if current.total(id) > count && !paths.include?(UNKNOWN_PATH)
            end
          end
        end
      end

      # A class, module or file body. Blocks written in a body carry its
      # base_label too ("block in <class:X>"), but may run from anywhere, and
      # operator methods such as << have labels starting with "<" as well.
      def body_frame?(location)
        label = location.label
        BODY_LABEL.match?(label) && label == location.base_label
      end

      def track(object)
        id = ID.bind_call(object)
        @modules[id] = object
        sweep if (@recorded += 1) % SWEEP_INTERVAL == 0
        id
      end

      # Drops records of targets the garbage collector has since freed.
      def sweep
        [*@mixins.values, *@counts.values].each do |by_target|
          by_target.delete_if { |id, _| !@modules.key?(id) }
        end
      end

      # A replaced constant can leave its old module alive under the same name;
      # such a name gets no evidence, as either module's could be the other's.
      def merge_mixins(result, names, target_name, type, by_mixin)
        by_mixin&.each do |id, paths|
          mixin = @modules[id]
          mixin_name = mixin && module_name(mixin)
          next unless mixin_name && names[mixin_name]&.one?

          merged = (result[[target_name, type, mixin_name]] ||= [])
          merged.concat(paths - merged)
        end
      end

      def named_modules
        by_name = Hash.new { |hash, name| hash[name] = [] }
        ObjectSpace.each_object(Module) do |mod|
          name = module_name(mod)
          by_name[name] << mod if name
        end
        by_name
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
