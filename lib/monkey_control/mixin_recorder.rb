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
    INSTANCE_METHOD = Module.instance_method(:instance_method)
    SINGLETON_CLASS = Kernel.instance_method(:singleton_class)
    ID = BasicObject.instance_method(:__id__)
    # Records live in the main Ractor; definitions elsewhere go unrecorded
    # rather than failing on the recorder's state.
    MAIN_RACTOR = Ractor.current

    METHOD_HOOKS = %w[method_added singleton_method_added].freeze
    # A copied method keeps its original location, so it is credited to the
    # code that copied it, but only through these explicit calls: the alias
    # keyword looks like def on the stack, module_function copies are
    # visibility changes, and methods a native extension defines while being
    # required would otherwise be credited to whoever required it.
    COPY_LABELS = %w[alias_method define_method define_singleton_method].freeze
    MIXIN_STACK_DEPTH = 16
    BODY_LABEL = /\A<(?:(?:class|module):.+|top \(required\)|main)>\z/
    # Stands for frames past MIXIN_STACK_DEPTH; it attributes to no source.
    UNKNOWN_PATH = "(unknown)"
    # Deep enough for a signature library's redefinition nested in the
    # method_added dispatch of the declaration (Sorbet needs about 12 frames).
    METHOD_STACK_DEPTH = 32

    module ModuleHooks
      def include(*modules)
        result = super
        MixinRecorder.record_mixin(self, modules, MixinRecorder.callers(MIXIN_STACK_DEPTH))
        result
      end

      def prepend(*modules)
        result = super
        MixinRecorder.record_mixin(self, modules, MixinRecorder.callers(MIXIN_STACK_DEPTH))
        result
      end

      private

      def extend_object(object)
        result = super
        if MixinRecorder.extension_recorded?(object)
          MixinRecorder.record_extension(object, self, MixinRecorder.callers(MIXIN_STACK_DEPTH))
        end
        result
      end

      # Only the immediate caller is read up front; deeper frames are needed
      # only when another method_added hook runs first.
      def method_added(name)
        MixinRecorder.record_method(self, :instance_method, name, MixinRecorder.callers(1).first)
        super
      end

      def singleton_method_added(name)
        MixinRecorder.record_method(self, :singleton_method, name, MixinRecorder.callers(1).first)
        super
      end
    end

    # The current definition of a method (fingerprint, to tell whether it is
    # still current): its actor (path, line), whether the actor copied it (copy), the
    # method_added dispatch it was made from (dispatch, until the declaration
    # it wraps is confirmed), the confirmed declaration site of the method it
    # wraps (declaration), every actor since that declaration (wrappers), and,
    # with a declaration, the method's own source lines (span).
    Definition = Struct.new(:fingerprint, :path, :line, :copy, :dispatch, :declaration, :wrappers, :span)

    # Records are keyed by object id (identity, never reused, and calling no
    # method of the module) and hold no reference to modules, so recording for
    # a whole test suite does not keep temporary classes alive. A weak id map
    # finds mixins again and lets records of collected targets be swept.
    # Other objects are recorded only when they are scanned global objects.
    SWEEP_INTERVAL = 10_000

    @mixins = {ancestor: {}, singleton_ancestor: {}}
    @methods = {instance_method: {}, singleton_method: {}}
    @modules = ObjectSpace::WeakMap.new
    @recorded = 0
    @global_objects = {}.compare_by_identity
    @installed = false
    @failed = false

    class << self
      def install
        return if @installed

        require_relative "scanner"
        Scanner::GLOBAL_OBJECTS.each_value { |object| @global_objects[object.call] = true }
        PREPEND.bind_call(Module, ModuleHooks)
        @installed = true
      end

      def installed?
        @installed
      end

      def hook_module?(mod)
        ModuleHooks.equal?(mod)
      end

      # Checked before reading the stack: other objects are never recorded.
      # The frames above the calling hook. Captured here rather than in the hook
      # so a module's own caller_locations is never invoked.
      def callers(depth) = caller_locations(2, depth)

      def extension_recorded?(object)
        recording? && (Module === object || @global_objects.key?(object))
      end

      def record_mixin(target, modules, locations)
        return unless recording?

        if SINGLETON_CLASS_P.bind_call(target)
          store_mixins(:singleton_ancestor, ATTACHED_OBJECT.bind_call(target), modules, locations)
        else
          store_mixins(:ancestor, target, modules, locations)
        end
      rescue
        fail_closed
      end

      def record_extension(object, mod, locations)
        return unless recording?

        store_mixins(:singleton_ancestor, object, [mod], locations)
      rescue
        fail_closed
      end

      # Only copies and definitions seen through another method_added hook can
      # carry evidence; any other definition just clears the earlier one.
      def record_method(target, type, name, frame)
        return unless recording?
        # Methods of a singleton class's own singleton class are not scanned.
        return if type == :singleton_method && SINGLETON_CLASS_P.bind_call(target)

        label = frame&.base_label
        if frame && method_hook?(frame)
          # Another method_added hook ran first: skip it to reach the actor and
          # look for an enclosing method_added dispatch it was made from.
          frames = caller_locations(3, METHOD_STACK_DEPTH)
          actor_index = frames.index { |location| !method_hook?(location) }
          actor = actor_index && frames[actor_index]
          dispatch = actor && dispatch_site(frames.drop(actor_index + 1))
          chain = actor && frames.drop(actor_index)
        elsif COPY_LABELS.include?(label)
          actor = frame
        end

        method = actor && own_method((type == :singleton_method) ? SINGLETON_CLASS.bind_call(target) : target, name)
        if method
          by_name = (@methods[type][track(target)] ||= {})
          current = by_name[name]
          # Only a redefinition carrying a declaration needs the whole chain.
          chain ||= caller_locations(2, METHOD_STACK_DEPTH) if current&.declaration && !dispatch
          by_name[name] = next_definition(current, method, actor, dispatch, chain)
        else
          @methods[type][ID.bind_call(target)]&.delete(name)
        end
      rescue
        fail_closed
      end

      # [class name, mixin type, module name] => actor paths.
      def mixin_actors(global_objects: {})
        result = {}
        return result if @failed

        each_named_module do |mod, name|
          @mixins.each { |type, by_target| merge_mixins(result, name, type, by_target[ID.bind_call(mod)]) }
        end
        global_objects.each do |label, object|
          merge_mixins(result, label, :singleton_ancestor, @mixins[:singleton_ancestor][ID.bind_call(object)])
        end
        result
      end

      # [class name, method type, method name] => {path:, copy:, declaration:, wrappers:}
      # of current definitions that are copies or wrap a declaration. Records
      # replaced by a definition the hook never saw, and two modules sharing a
      # name, give no evidence.
      def method_actors
        result = {}
        return result if @failed

        each_named_module do |mod, target_name|
          @methods.each do |type, by_target|
            owner = (type == :singleton_method) ? SINGLETON_CLASS.bind_call(mod) : mod
            by_target[ID.bind_call(mod)]&.each do |name, definition|
              next unless definition.copy || definition.declaration
              next unless fingerprint(own_method(owner, name)) == definition.fingerprint

              result[[target_name, type, name]] = {path: definition.path, copy: definition.copy,
                             declaration: definition.declaration, wrappers: definition.wrappers}
            end
          end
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
        @methods.each_value(&:clear)
      end

      # A mixin call made from a helper (a `plugin` method) is the choice of
      # whoever called that helper, and an include override can add modules of
      # its own, so the actor is every frame from the hook up to the nearest
      # class, module or file body.
      def store_mixins(type, target, modules, frames)
        # The recorder's own hook frames, and the C frames they call, carry this
        # file's path whenever a mixin runs inside another mixin's callback.
        frames = frames.reject { |location| location.path == __FILE__ }
        return if frames.empty?

        body = frames.index { |location| body_frame?(location) }
        actors = (body ? frames.first(body + 1) : frames).map { |location| path_of(location) }.uniq
        actors << UNKNOWN_PATH unless body
        return unless Module === target || @global_objects.key?(target)

        by_mixin = (@mixins[type][track(target)] ||= {})
        modules.each do |mixin|
          id = track(mixin)
          paths = (by_mixin[id] ||= [])
          paths.concat(actors - paths)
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
        (@mixins.values + @methods.values).each do |by_target|
          by_target.delete_if { |id, _| !@modules.key?(id) }
        end
      end

      def merge_mixins(result, target_name, type, by_mixin)
        by_mixin&.each do |id, paths|
          mixin = @modules[id]
          mixin_name = mixin && module_name(mixin)
          next unless mixin_name

          merged = (result[[target_name, type, mixin_name]] ||= [])
          merged.concat(paths - merged)
        end
      end

      # A replaced constant can leave its old module alive under the same name;
      # such a name gets no evidence, as either module's could be the other's.
      def each_named_module
        by_name = Hash.new { |hash, name| hash[name] = [] }
        ObjectSpace.each_object(Module) do |mod|
          name = module_name(mod)
          by_name[name] << mod if name
        end
        by_name.each { |name, mods| yield mods.first, name if mods.one? }
      end

      # The hook method itself, not a block written in it: such a block, like a
      # def inside it, may run from anywhere.
      def method_hook?(location)
        METHOD_HOOKS.include?(location.base_label) && !location.label.to_s.include?(" in ")
      end

      # The frame that triggered the nearest enclosing method_added dispatch.
      def dispatch_site(frames)
        hook = frames.index { |location| method_hook?(location) }
        return nil unless hook

        site = frames.drop(hook).find { |location| !method_hook?(location) }
        site && [path_of(site), site.lineno]
      end

      # Evidence belongs to the current definition. A wrapper made from the
      # method_added dispatch of a declaration, before that declaration's own
      # callback names it (Sorbet's order), keeps that declaration; later
      # redefinitions keep it only as part of the wrapper chain the policy then
      # has to agree with. A wrapper made after the declaration's callback
      # can't be told apart from one wrapping another method on the same line,
      # so it gets no declaration.
      def next_definition(current, method, actor, dispatch, chain)
        path = path_of(actor)
        line = actor.lineno
        copy = COPY_LABELS.include?(actor.base_label)
        if current&.dispatch == [path, line] && current.declaration.nil?
          # The declaration's own callback arrived after its wrapper's. Only a
          # def declares: a define_method body may come from anyone's block.
          current.declaration = path unless copy
          current.dispatch = nil
          current.fingerprint = fingerprint(method)
          current.span = span_of(method) if current.declaration
          return current
        end

        return Definition.new(fingerprint(method), path, line, copy, dispatch, nil, [path]) if dispatch
        if current&.declaration
          wrappers = current.wrappers | rewrap_paths(chain, current.span)
          return Definition.new(fingerprint(method), path, line, copy, nil, current.declaration, wrappers, span_of(method))
        end

        Definition.new(fingerprint(method), path, line, copy, nil, nil, [path])
      end

      # A wrapper may replace itself when first called (Sorbet does): every
      # frame from the redefinition up to the running wrapper's own block is
      # an actor. Anything else, such as another source calling the wrapping
      # library's helper, gets an unknown actor and so no declaration credit.
      def rewrap_paths(chain, span)
        path, lines = span
        running = path && chain&.index do |location|
          location.label.to_s.start_with?("block ") && location.path == path && lines.cover?(location.lineno)
        end
        return [UNKNOWN_PATH] unless running

        chain.first(running + 1).map { |location| path_of(location) }.uniq
      end

      # instance_method resolves through prepended modules; walk past them.
      def own_method(mod, name)
        method = INSTANCE_METHOD.bind_call(mod, name)
        method = method.super_method until method.nil? || ID.bind_call(method.owner) == ID.bind_call(mod)
        method
      rescue NameError
        nil
      end

      # Identifies a definition without holding on to its module: the hash
      # covers the method body (a distinct block for each define_method).
      # The exact lines of a Ruby method or block, so that no other block in
      # its file passes for it. Unavailable outside CRuby: no rewrap credit.
      def span_of(method)
        path = method.source_location&.first
        iseq = path && defined?(RubyVM::InstructionSequence) && RubyVM::InstructionSequence.of(method)
        first, _, last = iseq&.to_a&.dig(4, :code_location)
        [path, first..last] if first && last
      end

      def fingerprint(method)
        method && [method.hash, method.source_location]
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
