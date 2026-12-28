# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

# The recorder hooks Module for good, so each case runs in its own process.
class MonkeyControl::MixinRecorderTest < Minitest::Test
  LIB = File.expand_path("../../lib", __dir__)

  def run_ruby(script, dir: Dir.pwd)
    output, error, status = Open3.capture3(RbConfig.ruby, "-I", LIB, "-e", script, chdir: dir)
    assert status.success?, error
    JSON.parse(output)
  end

  def test_records_mixin_and_method_actors_without_reporting_its_hooks
    result = run_ruby(<<~RUBY)
      require "json"
      require "monkey_control/scanner"

      MonkeyControl::MixinRecorder.install

      module RecorderFixture
        module Included; end
        module Prepended; end
        module Extended; end

        class Target
          include Included
          prepend Prepended
          extend Extended

          define_method(:defined_by_method) {}
          alias_method "aliased_by_method", :defined_by_method
          singleton_class.define_method(:singleton_defined) {}
        end
      end
      ENV.extend(RecorderFixture::Extended)
      RecorderFixture::Twin = Class.new { include RecorderFixture::Included }
      OLD_TWIN = RecorderFixture::Twin
      RecorderFixture.send(:remove_const, :Twin)
      class RecorderFixture::Twin; end
      class RecorderFixture::Unhashable
        def self.hash = raise("not hashable")
        # Raises during boot only; the scan itself compares modules.
        def self.equal?(other) = $booted ? super : raise("not comparable")
        include RecorderFixture::Included
        define_method(:defined_by_method) {}
      end

      $booted = true
      snapshot = MonkeyControl::Scanner.new.call
      puts JSON.generate(
        mixins: snapshot.mixin_actors.keys,
        methods: snapshot.method_actors.to_h { |key, actor| [key.join(" "), [actor.path, actor.copy]] },
        module_ancestors: snapshot.classes.fetch("Module").ancestors,
        kernel_ancestors: snapshot.classes.fetch("Kernel").ancestors
      )
    RUBY

    target = "RecorderFixture::Target"
    assert_includes result.fetch("mixins"), [target, "ancestor", "RecorderFixture::Included"]
    assert_includes result.fetch("mixins"), [target, "ancestor", "RecorderFixture::Prepended"]
    assert_includes result.fetch("mixins"), [target, "singleton_ancestor", "RecorderFixture::Extended"]
    assert_includes result.fetch("mixins"), ["ENV", "singleton_ancestor", "RecorderFixture::Extended"]
    assert_includes result.fetch("mixins"), ["RecorderFixture::Unhashable", "ancestor", "RecorderFixture::Included"]
    methods = result.fetch("methods")
    assert_equal ["-e", true], methods.fetch("#{target} instance_method defined_by_method")
    assert_equal ["-e", true], methods.fetch("#{target} instance_method aliased_by_method")
    assert_equal ["-e", true], methods.fetch("#{target} singleton_method singleton_defined")
    assert_equal ["-e", true], methods.fetch("RecorderFixture::Unhashable instance_method defined_by_method")
    refute_includes result.fetch("mixins"), ["RecorderFixture::Twin", "ancestor", "RecorderFixture::Included"]
    refute_includes result.fetch("module_ancestors"), "MonkeyControl::MixinRecorder::ModuleHooks"
    refute_includes result.fetch("kernel_ancestors"), "MonkeyControl::MixinRecorder::ModuleHooks"
  end

  def test_recording_does_not_change_ruby_semantics
    script = <<~RUBY
      require "json"
      require "monkey_control/mixin_recorder"
      MonkeyControl::MixinRecorder.install if ARGV.first == "install"

      module Visibility
        private
        define_method(:private_defined) {}
        alias_method :private_alias, :private_defined
        protected
        define_method(:protected_defined) {}
        public
        def public_defined; end
        alias_method :public_alias, :public_defined
        private
        alias_method :private_alias_of_public, :public_defined
      end

      module Hasher
        extend self
        def hash(text) = text.sum
        define_method(:digest) { |text| hash(text) }
        include Comparable
      end

      class Unhashable
        def self.hash = raise("not hashable")
        include Comparable
        alias_method :copied, :clamp
      end

      class Stacked
        def self.caller_locations = :own
        include Comparable
        def defined_after; end
      end

      module Functions
        module_function
        define_method(:defined_function) { :called }
        def plain_function; end
      end

      module Refined
        refine(String) { def shout = upcase }
      end
      using Refined

      mixin = Module.new
      klass = Class.new
      object = Object.new
      refinement_include = begin
        Module.new { refine(String) { include Comparable } }
        "allowed"
      rescue Exception => e # standard:disable Lint/RescueException
        e.class.name
      end

      puts JSON.generate(
        public: Visibility.public_instance_methods(false).sort,
        protected: Visibility.protected_instance_methods(false).sort,
        private: Visibility.private_instance_methods(false).sort,
        function_singletons: Functions.singleton_methods.sort,
        function_privates: Functions.private_instance_methods(false).sort,
        function_result: Functions.defined_function,
        include_returns_self: klass.include(mixin).equal?(klass),
        prepend_returns_self: klass.prepend(Module.new).equal?(klass),
        extend_returns_self: object.extend(mixin).equal?(object),
        define_method_result: Class.new { break define_method(:x) {} },
        refinement: "loud".shout,
        overridden_hash: Hasher.digest("ab"),
        overridden_caller_locations: Stacked.caller_locations,
        refinement_include: refinement_include
      )
    RUBY

    plain = run_ruby(script)
    recorded = run_ruby(script.sub("ARGV.first", '"install"'))

    assert_equal plain, recorded
    assert_equal %w[private_alias private_defined], recorded.fetch("private")
    assert_equal %w[protected_defined], recorded.fetch("protected")
    assert_equal %w[defined_function plain_function], recorded.fetch("function_singletons")
  end

  def test_other_ractors_define_and_mix_in_unrecorded
    result = run_ruby(<<~RUBY)
      require "json"
      require "monkey_control/mixin_recorder"
      Warning[:experimental] = false
      MonkeyControl::MixinRecorder.install

      ractor = Ractor.new do
        klass = Class.new do
          include Comparable
          define_method(:defined) { :ok }
          def self.singleton = :ok
        end
        Object.new.extend(Enumerable)
        klass.new.defined
      end
      puts JSON.generate(ractor.respond_to?(:value) ? ractor.value : ractor.take)
    RUBY

    assert_equal "ok", result
  end

  def test_recording_does_not_retain_temporary_classes_or_objects
    result = run_ruby(<<~RUBY)
      require "json"
      require "monkey_control/mixin_recorder"
      MonkeyControl::MixinRecorder.install

      references = ObjectSpace::WeakMap.new
      create = lambda do |index|
        klass = Class.new { include Comparable }
        klass.define_method(:copied) {}
        klass.singleton_class.alias_method(:copied_new, :new)
        object = Object.new.extend(Comparable)
        references[klass] = index
        references[object] = index
      end
      200.times(&create)
      3.times { GC.start(full_mark: true, immediate_sweep: true) }
      retained = references.size
      # Records of collected classes are swept as recording goes on.
      20_000.times { Class.new { include Comparable } }
      3.times { GC.start(full_mark: true, immediate_sweep: true) }
      10_000.times { Class.new { include Comparable } }
      records = MonkeyControl::MixinRecorder.instance_variable_get(:@mixins).fetch(:ancestor).size
      puts JSON.generate([retained, records])
    RUBY

    retained, records = result
    assert_operator retained, :<, 400
    assert_operator records, :<, 20_000
  end

  # owner, wrapper and plugin are separate gems. wrapper's Sig mimics Sorbet:
  # its method_added redefines the method before calling super. Later has a
  # hook that calls super first.
  FIXTURES = {
    "wrapper/lib/wrapper.rb" => <<~RUBY,
      module Wrapper
        def self.wrap(mod, name)
          original = mod.instance_method(name)
          mod.send(:define_method, name) { |*args, &block| original.bind_call(self, *args, &block) }
        end

        module Sig
          def sig = @pending = true

          def method_added(name)
            Wrapper.wrap(self, name) if @pending && !(@pending = false)
            super
          end

          def singleton_method_added(name)
            Wrapper.wrap(singleton_class, name) if @pending && !(@pending = false)
            super
          end
        end

        # Replaces its wrapper on first call, as Sorbet does.
        module Lazy
          def sig = @pending = true

          def method_added(name)
            if @pending && !(@pending = false)
              original = instance_method(name)
              define_method(name) do |*args, &block|
                self.class.send(:define_method, name) { |*inner, &blk| original.bind_call(self, *inner, &blk) }
                original.bind_call(self, *args, &block)
              end
            end
            super
          end
        end

        # A block after Lazy's wrapper in this file, run for any caller.
        def self.wrap_all(mod, names) = names.each { |name| wrap(mod, name) }

        # Wrap another method while handling a declaration on its line.
        module Sweeper
          def method_added(name)
            super
            Wrapper.wrap(self, :swept) if name == :trigger
          end
        end

        module SweeperFirst
          def method_added(name)
            Wrapper.wrap(self, :swept_first) if name == :trigger_first
            super
          end
        end

        module SuperFirst
          def sig = @pending = true

          def method_added(name)
            super
            Wrapper.wrap(self, name) if @pending && !(@pending = false)
          end
        end
      end
    RUBY
    "owner/lib/owner.rb" => <<~RUBY,
      require "wrapper"

      module Owner
        class Base
          # Lets callers mix modules in, as Sequel's or Roda's plugin does.
          def self.plugin(mod) = include(mod)
          define_singleton_method(:block_plugin) { |mod| include(mod) }
          def self.<<(mod) = include(mod)
        end

        class Typed < Base
          extend Wrapper::Sig

          sig
          def typed = :typed

          sig
          def self.class_typed = :class_typed

          def self.typed_method(name, &body) = sig && define_method(name, &body)
          def self.configure(&block) = class_eval(&block)
        end

        class Later
          extend Wrapper::SuperFirst

          sig
          def later = :later

          def self.later_method(name, &body) = sig && define_method(name, &body)
        end

        class LazyTyped
          extend Wrapper::Lazy

          sig
          def lazy = :lazy

          sig
          def lazy_later = :lazy
        end
        LazyTyped.new.lazy

        class Plain < Base
          def plain = :plain
          def original = :original
          def restored = :restored
        end

        # The owner's own integration, made from a mixin callback.
        module Typing
          def self.included(base) = base.extend(Wrapper::Sig)
        end

        class Hooked
          include Typing
        end
      end

      require "plugin"

      module Owner
        class Plain
          singleton_class.include(Plugin::Extension)
          include Plugin::Chosen
          plugin Plugin::ChosenThroughHelper
          def restored = :restored_again
        end

        module Helpers; end

        class Swept
          extend Wrapper::Sweeper
          def swept = :swept; def trigger = :trigger # standard:disable Style/Semicolon
        end

        class SweptFirst
          extend Wrapper::SweeperFirst
          def swept_first = :swept; def trigger_first = :trigger # standard:disable Style/Semicolon
        end

        class Later
          include Helpers
        end
      end
    RUBY
    "plugin/lib/plugin.rb" => <<~RUBY,
      module Plugin
        module Extension; end
        module Chosen; end
        module ChosenThroughHelper; end
        module ThroughOwnerHelper; end
        module ThroughOwnerBlock; end
        module ThroughOwnerOperator; end

        # Only named like a hook; its block runs through an owner helper.
        module Laundry
          def self.method_added(target) = target.configure { sig && def laundered = :plugin }
        end
        module Injected; end

        # Adds its own module to whatever the class includes.
        module Injector
          def include(*modules) = super(*modules, Injected)
        end
      end

      require "plugin/patches"
    RUBY
    "plugin/lib/plugin/patches.rb" => <<~RUBY
      Owner::Plain.extend(Plugin::Extension)
      Wrapper.wrap(Owner::Plain, :plain)
      Owner::Plain.alias_method(:restored, :original)
      Owner::Plain.plugin(Plugin::ThroughOwnerHelper)
      Owner::Plain.block_plugin(Plugin::ThroughOwnerBlock)
      Owner::Plain << Plugin::ThroughOwnerOperator
      Owner::Typed.typed_method(:through_typed_helper) { :plugin }
      Owner::Later.later_method(:through_later_helper) { :plugin }
      Plugin::Laundry.method_added(Owner::Typed)
      Wrapper.wrap(Owner::Typed.singleton_class, :class_typed)
      Wrapper.wrap_all(Owner::LazyTyped, [:lazy_later])
      Owner::Later.singleton_class.prepend(Plugin::Injector)

      # Hides later definitions on Typed from the recorder, but not from Sig.
      Owner::Base.define_singleton_method(:method_added) { |_name| }
      class Owner::Typed
        sig
        def typed = :replaced
      end
    RUBY
  }.freeze

  def test_owner_integrations_are_exempt_and_foreign_patches_reported
    Dir.mktmpdir do |dir|
      FIXTURES.each do |path, source|
        FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
        File.write(File.join(dir, path), source)
      end

      result = run_ruby(<<~RUBY, dir: dir)
        require "json"
        require "monkey_control"

        MonkeyControl::MixinRecorder.install
        %w[owner wrapper plugin].each { |name| $LOAD_PATH << File.join(Dir.pwd, name, "lib") }
        require "owner"
        raise "wrapper broke the method" unless Owner::Typed.new.typed == :replaced

        Spec = Struct.new(:name, :full_gem_path)
        attribution = MonkeyControl::SourceAttribution.new(
          specs: %w[owner wrapper plugin].map { |name| Spec.new(name, File.join(Dir.pwd, name)) },
          app_root: File.join(Dir.pwd, "app"), stdlib_dirs: []
        )
        snapshot = MonkeyControl::Scanner.new.call
        provenance = MonkeyControl::Provenance.new(snapshot: snapshot, attribution: attribution,
          pristine: MonkeyControl::PristineRuby.new(MonkeyControl::Snapshot.new(classes: {})))
        violations = MonkeyControl::Policy.new(snapshot: snapshot, provenance: provenance,
          allowlist: MonkeyControl::Allowlist.new, todolist: MonkeyControl::Todolist.new).violations
        puts JSON.generate(violations.select { |v| v.class_name.start_with?("Owner::") }
          .map { |v| [v.class_name, v.type.to_s, v.name.to_s, v.source_gem] }.sort)
      RUBY

      assert_equal [
        ["Owner::Base", "singleton_method", "method_added", "plugin"],
        ["Owner::Later", "ancestor", "Plugin::Injected", "plugin"],
        ["Owner::Later", "instance_method", "later", "wrapper"],
        ["Owner::Later", "instance_method", "through_later_helper", "wrapper"],
        ["Owner::Later", "singleton_ancestor", "Plugin::Injector", "plugin"],
        ["Owner::LazyTyped", "instance_method", "lazy_later", "wrapper"],
        ["Owner::Plain", "ancestor", "Plugin::ThroughOwnerBlock", "plugin"],
        ["Owner::Plain", "ancestor", "Plugin::ThroughOwnerHelper", "plugin"],
        ["Owner::Plain", "ancestor", "Plugin::ThroughOwnerOperator", "plugin"],
        ["Owner::Plain", "instance_method", "plain", "wrapper"],
        ["Owner::Plain", "singleton_ancestor", "Plugin::Extension", "plugin"],
        ["Owner::Swept", "instance_method", "swept", "wrapper"],
        ["Owner::SweptFirst", "instance_method", "swept_first", "wrapper"],
        ["Owner::Typed", "instance_method", "laundered", "plugin"],
        ["Owner::Typed", "instance_method", "through_typed_helper", "wrapper"],
        ["Owner::Typed", "instance_method", "typed", "wrapper"],
        ["Owner::Typed", "singleton_method", "class_typed", "wrapper"]
      ], result
    end
  end
end
