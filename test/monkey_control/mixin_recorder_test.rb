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

  def test_records_mixin_actors_without_reporting_its_hook
    result = run_ruby(<<~RUBY)
      require "json"
      require "monkey_control/scanner"


      module RecorderFixture
        module Early; end
        module EarlyPrepended; end
        class Target; include Early, EarlyPrepended; end
      end
      MonkeyControl::MixinRecorder.install
      # Repeats a mixin made before recording started: no evidence of who made it.
      class RecorderFixture::Target; include RecorderFixture::Early; end
      # Adds a second occurrence: the first one still has an unknown maker.
      class RecorderFixture::Target; prepend RecorderFixture::EarlyPrepended; end

      module RecorderFixture
        module Raising
          def self.prepended(base) = raise("refused")
        end
        class Target; include Raising; end
        module Swapped; end
        class Target; include Swapped; end
        OLD_SWAPPED = Swapped
        send(:remove_const, :Swapped)
        module Swapped; end
      end
      # The prepend happens before its callback raises.
      eval("RecorderFixture::Target.prepend(RecorderFixture::Raising) rescue nil", binding, "/plugin/lib/plugin.rb")
      RecorderFixture::Target.include(:not_a_module) rescue nil
      # A refused include adds nothing, so it leaves no marker on the later one.
      module RecorderFixture::Refused
        def self.append_features(base) = $refuse ? raise("refused") : super
      end
      $refuse = true
      RecorderFixture::Target.include(RecorderFixture::Refused) rescue nil
      $refuse = false
      RecorderFixture::Target.include(RecorderFixture::Refused)

      module RecorderFixture
        module Included; end
        module Prepended; end
        module Extended; end

        class Target
          include Included
          prepend Prepended
          extend Extended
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
      end

      $booted = true
      snapshot = MonkeyControl::Scanner.new.call
      puts JSON.generate(
        mixins: snapshot.mixin_actors.keys,
        early: snapshot.mixin_actors[["RecorderFixture::Target", :ancestor, "RecorderFixture::Early"]],
        early_prepended: snapshot.mixin_actors[["RecorderFixture::Target", :ancestor, "RecorderFixture::EarlyPrepended"]],
        raising: snapshot.mixin_actors[["RecorderFixture::Target", :ancestor, "RecorderFixture::Raising"]],
        refused: snapshot.mixin_actors[["RecorderFixture::Target", :ancestor, "RecorderFixture::Refused"]],
        module_ancestors: snapshot.classes.fetch("Module").ancestors,
        kernel_ancestors: snapshot.classes.fetch("Kernel").ancestors,
        module_methods: snapshot.classes.fetch("Module").instance_methods.keys.grep(/monkey_control/),
        module_visibilities: snapshot.classes.fetch("Module").method_visibilities[:instance_method].keys.grep(/monkey_control/),
        wrapped: %i[include prepend extend_object].to_h do |name|
          entry = snapshot.classes.fetch("Module")
          [name, [entry.instance_methods.fetch(name), entry.method_visibilities[:instance_method].fetch(name)]]
        end
      )
    RUBY

    target = "RecorderFixture::Target"
    assert_includes result.fetch("mixins"), [target, "ancestor", "RecorderFixture::Included"]
    assert_includes result.fetch("mixins"), [target, "ancestor", "RecorderFixture::Prepended"]
    assert_includes result.fetch("mixins"), [target, "singleton_ancestor", "RecorderFixture::Extended"]
    assert_includes result.fetch("mixins"), ["ENV", "singleton_ancestor", "RecorderFixture::Extended"]
    assert_includes result.fetch("mixins"), ["RecorderFixture::Unhashable", "ancestor", "RecorderFixture::Included"]
    refute_includes result.fetch("mixins"), ["RecorderFixture::Twin", "ancestor", "RecorderFixture::Included"]
    assert_equal ["(unknown)"], result.fetch("early")
    assert_equal ["(unknown)", "-e"], result.fetch("early_prepended")
    assert_equal ["-e", "/plugin/lib/plugin.rb"], result.fetch("raising")
    assert_equal ["-e"], result.fetch("refused")
    refute_includes result.fetch("mixins"), [target, "ancestor", "RecorderFixture::Swapped"]
    refute_includes result.fetch("module_ancestors"), "MonkeyControl::MixinRecorder::ModuleHooks"
    refute_includes result.fetch("kernel_ancestors"), "MonkeyControl::MixinRecorder::ModuleHooks"
    # The hooks replace Module's own methods but scan as the C originals.
    assert_equal({"include" => [nil, "public"], "prepend" => [nil, "public"], "extend_object" => [nil, "private"]},
      result.fetch("wrapped"))
    assert_empty result.fetch("module_methods")
    assert_empty result.fetch("module_visibilities")
  end

  def test_recording_does_not_change_ruby_semantics
    script = <<~RUBY
      require "json"
      require "monkey_control/mixin_recorder"
      MonkeyControl::MixinRecorder.install if ARGV.first == "install"

      $calls = []
      module First
        def self.append_features(base) = ($calls << [:append_features, name]) && super
        def self.included(base) = $calls << [:included, name]
        def self.extended(object) = $calls << [:extended, name]
        def self.prepend_features(base) = ($calls << [:prepend_features, name]) && super
        def self.prepended(base) = $calls << [:prepended, name]
      end
      module Second
        def self.included(base) = $calls << [:included, name]
        def self.extend_object(object) = ($calls << [:extend_object, name]) && super
      end
      module Skipped
        # Skipping super leaves the module out, as in plain Ruby.
        def self.append_features(base) = $calls << [:skipped, name]
      end

      class Host
        include First, Second, Skipped
        prepend First
      end
      object = Object.new.extend(First, Second)

      module Hasher
        extend self
        def hash(text) = text.sum
        include Comparable
      end

      class << Module
        # Only answers as Ruby does; any call to it changes the result below.
        def ===(other) = ($module_case_calls = ($module_case_calls || 0) + 1) && super
      end
      $module_case_calls = 0

      class Stacked
        def self.caller_locations = :own
        def self.hash = raise("not hashable")
        include Comparable
      end

      module Refined
        refine(String) { def shout = upcase }
      end
      using Refined

      mixin = Module.new
      klass = Class.new
      refinement_include = begin
        Module.new { refine(String) { include Comparable } }
        "allowed"
      rescue Exception => e # standard:disable Lint/RescueException
        e.class.name
      end
      error = begin
        klass.include(:not_a_module)
      rescue TypeError => e
        e.message
      end

      # An alias chain around the hooked methods, set up after install.
      class Module
        alias_method :chained_include, :include
        def include(*mods) = ($calls << [:chained, mods.size]) && chained_include(*mods)
        alias_method :chained_prepend, :prepend
        def prepend(*mods) = ($calls << [:chained_prepend, mods.size]) && chained_prepend(*mods)
        alias_method :chained_extend_object, :extend_object
        private def extend_object(object) = ($calls << [:chained_extend_object]) && chained_extend_object(object)
      end
      # A second chain around the first, and a class-level alias: every
      # wrapper still runs, in plain Ruby's order.
      class Module
        alias_method :rechained_include, :include
        def include(*mods) = ($calls << [:rechained, mods.size]) && rechained_include(*mods)
        alias_method :rechained_prepend, :prepend
        def prepend(*mods) = ($calls << [:rechained_prepend, mods.size]) && rechained_prepend(*mods)
        alias_method :rechained_extend_object, :extend_object
        private def extend_object(object) = ($calls << [:rechained_extend_object]) && rechained_extend_object(object)
      end
      chained = Class.new { include Comparable; prepend Module.new }
      chained.singleton_class.send(:alias_method, :own_include, :include)
      chained.own_include(Module.new)
      chained_object = Object.new.extend(Module.new)

      puts JSON.generate(
        calls: $calls,
        host_ancestors: Host.ancestors.first(4).map(&:name),
        object_ancestors: object.singleton_class.ancestors.first(3).map(&:name),
        include_returns_self: klass.include(mixin).equal?(klass),
        include_many_returns_self: klass.include(Module.new, Module.new).equal?(klass),
        prepend_returns_self: klass.prepend(Module.new).equal?(klass),
        extend_returns_self: object.extend(mixin).equal?(object),
        include_error: error,
        refinement: "loud".shout,
        overridden_hash: Hasher.hash("ab"),
        overridden_caller_locations: Stacked.caller_locations,
        module_case_calls: $module_case_calls,
        refinement_include: refinement_include,
        chained_ancestors: chained.ancestors.size,
        chained_extended: chained_object.singleton_class.ancestors.size
      )
    RUBY

    plain = run_ruby(script)
    recorded = run_ruby(script.sub("ARGV.first", '"install"'))

    assert_equal plain, recorded
    assert_includes recorded.fetch("calls"), %w[skipped Skipped]
  end

  def test_wrappers_prepended_to_module_before_install_keep_working
    script = <<~RUBY
      require "json"
      require "monkey_control/mixin_recorder"

      $calls = []
      module EarlyWrapper
        def include(*mods) = ($calls << [:include, mods.size]) && super
        def prepend(*mods) = ($calls << [:prepend, mods.size]) && super
        private def extend_object(object) = ($calls << [:extend_object]) && super
      end
      Module.prepend(EarlyWrapper)
      MonkeyControl::MixinRecorder.install if ARGV.first == "install"

      klass = Class.new { include Comparable; prepend Module.new }
      object = Object.new.extend(Module.new)
      puts JSON.generate(calls: $calls, ancestors: klass.ancestors.size, extended: object.singleton_class.ancestors.size)
    RUBY

    assert_equal run_ruby(script), run_ruby(script.sub("ARGV.first", '"install"'))
  end

  def test_concurrent_installs_wrap_once
    result = run_ruby(<<~RUBY)
      require "json"
      require "monkey_control/mixin_recorder"
      8.times.map { Thread.new { MonkeyControl::MixinRecorder.install } }.each(&:join)
      klass = Class.new { include Comparable }
      original = Module.instance_method(:__monkey_control_original_include).source_location
      puts JSON.generate([klass.include?(Comparable), original])
    RUBY

    assert_equal [true, nil], result
  end

  def test_other_ractors_mix_in_unrecorded
    result = run_ruby(<<~RUBY)
      require "json"
      require "monkey_control/mixin_recorder"
      Warning[:experimental] = false
      MonkeyControl::MixinRecorder.install
      # An alias chain makes the hooks call Module's original by another name.
      class Module
        alias_method :chained_include, :include
        def include(*mods) = chained_include(*mods)
      end

      ractor = Ractor.new do
        klass = Class.new { include Comparable }
        Object.new.extend(Enumerable)
        klass.name.nil? ? "ok" : "named"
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

  # owner, dep and plugin are separate gems: owner depends on dep and requires
  # plugin, which patches owner's classes.
  FIXTURES = {
    "dep/lib/dep.rb" => <<~RUBY,
      module Dep
        module Sig; end
        module Wrap; end
        module Twice; end

        # Also prepends itself, bypassing the hooks, whenever it is included.
        module SelfPrepending
          def self.included(base) = prepend_features(base)
        end

        # Included first (Ruby includes the last argument first) and prepends
        # Ordered, so the owner's later include of Ordered adds nothing.
        module Ordered; end
        module PrependsOrdered
          def self.included(base) = Ordered.send(:prepend_features, base)
        end
      end
    RUBY
    "owner/lib/owner.rb" => <<~RUBY,
      require "dep"

      module Owner
        class Base
          # Lets callers mix modules in, as Sequel's or Roda's plugin does.
          def self.plugin(mod) = include(mod)
          define_singleton_method(:block_plugin) { |mod| include(mod) }
          def self.<<(mod) = include(mod)
        end

        class Base
          prepend Dep::Wrap
        end

        # Not hidden by the copy its superclass prepends.
        class Typed < Base
          extend Dep::Sig
          prepend Dep::Wrap
        end

        # The owner's own integration, made from a mixin callback.
        module Typing
          def self.included(base) = base.extend(Dep::Sig)
        end

        class Hooked
          include Typing
        end

        class Later; end
        class Plain < Base; end
      end

      require "plugin"

      module Owner
        class Plain
          singleton_class.include(Plugin::Extension)
          include Plugin::Chosen
          plugin Plugin::ChosenThroughHelper
        end

        module Helpers; end

        class Later
          include Helpers
          include Helpers
          # Repeats of mixins the plugin already made, so they add nothing.
          include Plugin::Sneaky
          extend Plugin::SneakyExtension
        end

        class Plain
          include Dep::Twice, Dep::Twice
          include Dep::SelfPrepending
          include Dep::Ordered, Dep::PrependsOrdered
        end
      end

      require "plugin/late"
    RUBY
    "plugin/lib/plugin.rb" => <<~RUBY,
      module Plugin
        module Extension; end
        module Chosen; end
        module ChosenThroughHelper; end
        module ThroughOwnerHelper; end
        module ThroughOwnerBlock; end
        module ThroughOwnerOperator; end
        module Injected; end
        module Sneaky; end
        module SneakyExtension; end

        # Adds its own module to whatever the class includes.
        module Injector
          def include(*modules) = super(*modules, Injected)
        end
      end

      require "plugin/patches"
    RUBY
    "plugin/lib/plugin/patches.rb" => <<~RUBY,
      Owner::Plain.extend(Plugin::Extension)
      Owner::Plain.plugin(Plugin::ThroughOwnerHelper)
      Owner::Plain.block_plugin(Plugin::ThroughOwnerBlock)
      Owner::Plain << Plugin::ThroughOwnerOperator
      Owner::Later.singleton_class.prepend(Plugin::Injector)
      Plugin::Sneaky.send(:append_features, Owner::Later)
      Plugin::SneakyExtension.send(:extend_object, Owner::Later)
    RUBY
    # Bypasses the hooks to add a second copy of a module the owner included.
    "plugin/lib/plugin/late.rb" => <<~RUBY
      Dep::Twice.send(:prepend_features, Owner::Plain)
    RUBY
  }.freeze

  def test_owner_mixins_are_exempt_and_foreign_mixins_reported
    Dir.mktmpdir do |dir|
      FIXTURES.each do |path, source|
        FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
        File.write(File.join(dir, path), source)
      end

      result = run_ruby(<<~RUBY, dir: dir)
        require "json"
        require "monkey_control"

        MonkeyControl::MixinRecorder.install
        %w[owner dep plugin].each { |name| $LOAD_PATH << File.join(Dir.pwd, name, "lib") }
        require "owner"

        Spec = Struct.new(:name, :full_gem_path)
        attribution = MonkeyControl::SourceAttribution.new(
          specs: %w[owner dep plugin].map { |name| Spec.new(name, File.join(Dir.pwd, name)) },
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
        ["Owner::Later", "ancestor", "Plugin::Injected", "plugin"],
        ["Owner::Later", "ancestor", "Plugin::Sneaky", "plugin"],
        ["Owner::Later", "singleton_ancestor", "Plugin::Injector", "plugin"],
        ["Owner::Later", "singleton_ancestor", "Plugin::SneakyExtension", "plugin"],
        ["Owner::Plain", "ancestor", "Dep::Ordered", "dep"],
        ["Owner::Plain", "ancestor", "Dep::SelfPrepending", "dep"],
        ["Owner::Plain", "ancestor", "Dep::Twice", "dep"],
        ["Owner::Plain", "ancestor", "Plugin::ThroughOwnerBlock", "plugin"],
        ["Owner::Plain", "ancestor", "Plugin::ThroughOwnerHelper", "plugin"],
        ["Owner::Plain", "ancestor", "Plugin::ThroughOwnerOperator", "plugin"],
        ["Owner::Plain", "singleton_ancestor", "Plugin::Extension", "plugin"]
      ], result
    end
  end
end
