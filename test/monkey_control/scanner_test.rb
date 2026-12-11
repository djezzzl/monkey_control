# frozen_string_literal: true

require "test_helper"
require "monkey_control/scanner"

module MonkeyControlScannerFixtures
  class Undefining
    undef_method :frozen?

    def temporary_helper
    end
    undef_method :temporary_helper

    class << self
      undef_method :allocate
    end
  end

  class Plain
    def regular_method
    end

    def self.private_class_method_example
    end
    private_class_method :private_class_method_example

    def self.class_method
    end
  end

  module VisibilityMixin
    def mixin_method
    end
  end

  class VisibilityParent
    include VisibilityMixin

    def inherited_method
    end

    def self.inherited_class_method
    end

    def aliased_original
    end
    alias_method :aliased_method, :aliased_original
  end

  module VisibilityRepeatedMixin
    def repeated_method
    end
  end

  module VisibilityDeepMixin
    def deep_method
    end
  end

  module VisibilityHostMixin
    def host_mixin_method
    end
  end

  class VisibilityMiddle < VisibilityParent
    include VisibilityDeepMixin

    protected :inherited_method
  end

  class VisibilityChild < VisibilityMiddle
    include VisibilityHostMixin
    include VisibilityRepeatedMixin

    private :inherited_method, :mixin_method, :host_mixin_method, :repeated_method, :deep_method, :aliased_method
    private_class_method :inherited_class_method

    def overridden_method
    end
  end

  # Included again further up, after the child changed its visibility.
  VisibilityParent.include(VisibilityRepeatedMixin, VisibilityDeepMixin)

  module Prependable
    def regular_method
      "prepended"
    end
  end

  class WithPrepend
    def regular_method
    end
  end
  WithPrepend.prepend(Prependable)

  AnonModule = Module.new

  module Mixin; end

  module Extension; end

  class MixinParent
    include Mixin
  end

  class MixinChild < MixinParent
    extend Extension
  end

  class RePrepender < MixinParent
    prepend Mixin
  end

  class PrependingParent
    prepend Mixin
  end

  class PrependingChild < PrependingParent
  end

  module Inner; end

  module Outer
    include Inner
  end

  class NestedHost
    include Outer
  end

  module IncludesMixin
    include Mixin
  end

  class IncludesAndPrependsTheSame
    include Mixin
    prepend Mixin
  end

  class IncludesAndPrepends
    include IncludesMixin
    prepend Mixin
  end

  class ShadowedAnonymousMixins
    include(Module.new {
      def shadowed
      end
    })
    prepend(Module.new {
      def shadowed
      end
    })
  end

  class AnonymousMixinHost
    OWN_LINE = __LINE__ + 1
    def own
    end
    include(Module.new {
      def included_anonymously
      end
    })
    prepend(Module.new {
      def own
      end

      def prepended_anonymously
      end
    })
    extend(Module.new {
      def extended_anonymously
      end
    })
    include(Module.new { include Mixin })
  end

  GLOBAL_LINE = __LINE__ + 2
  GLOBAL = Object.new
  def GLOBAL.added
  end
  GLOBAL.extend(Mixin)
  GLOBAL.extend(Module.new {
    def extended_anonymously
    end
  })
  class << GLOBAL
    undef_method :frozen?
    private :to_s
  end

  class OverridesReflection
    def self.name(_locale)
      "overridden"
    end

    def self.method(_name)
      :overridden
    end

    def self.real
    end
  end
end

class MonkeyControl::ScannerTest < Minitest::Test
  def setup
    @snapshot = MonkeyControl::Scanner.new.call
  end

  def test_captures_instance_methods_with_source_location
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::Plain")
    assert_includes entry.instance_methods.keys, :regular_method
    path, line = entry.instance_methods[:regular_method]
    assert_match(/scanner_test\.rb\z/, path)
    assert_kind_of Integer, line
  end

  def test_captures_singleton_methods
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::Plain")
    assert_includes entry.singleton_methods.keys, :class_method
  end

  def test_captures_prepended_modules
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::WithPrepend")
    assert_equal ["MonkeyControlScannerFixtures::Prependable"], entry.ancestors
  end

  def test_extensions_are_recorded_apart_from_inclusions
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::MixinChild")
    assert_empty entry.ancestors
    assert_equal ["MonkeyControlScannerFixtures::Extension"], entry.singleton_ancestors
  end

  def test_mixins_prepended_to_the_superclass_belong_to_the_superclass
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::PrependingChild")
    assert_empty entry.ancestors
  end

  def test_inherited_mixins_belong_to_the_superclass
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::MixinParent")
    assert_equal ["MonkeyControlScannerFixtures::Mixin"], entry.ancestors
  end

  def test_prepending_a_module_the_superclass_includes_is_kept
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::RePrepender")
    assert_equal ["MonkeyControlScannerFixtures::Mixin"], entry.ancestors
  end

  def test_modules_brought_by_another_mixin_belong_to_that_mixin
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::NestedHost")
    assert_equal ["MonkeyControlScannerFixtures::Outer"], entry.ancestors
  end

  def test_skips_anonymous_modules
    @snapshot.classes.each_key do |name|
      refute_nil name
      refute_empty name
    end
  end

  def test_skips_modules_nested_in_anonymous_ones
    nested = Module.new.const_set(:Nested, Class.new)
    snapshot = MonkeyControl::Scanner.new.call

    assert_match(/\A#<Module:0x\h+>::Nested\z/, nested.name)
    refute_includes snapshot.classes.keys, nested.name
  end

  def test_core_classes_present
    assert_includes @snapshot.classes.keys, "String"
    assert_includes @snapshot.classes.keys, "Array"
    assert_includes @snapshot.classes.keys, "Hash"
  end

  def test_core_methods_have_nil_source_location
    string_entry = @snapshot.classes.fetch("String")
    # :length is a C-defined method
    assert_nil string_entry.instance_methods[:length],
      "C-defined methods should have nil source_location"
  end

  def test_classes_overriding_reflection_methods_are_scanned
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::OverridesReflection")
    assert_equal %i[method name real], entry.singleton_methods.keys.sort
    refute_nil entry.singleton_methods[:real]
  end

  def test_own_methods_are_read_from_the_class_itself_not_through_prepends
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::AnonymousMixinHost")
    assert_equal [:own], entry.instance_methods.keys
    assert_equal [__FILE__, MonkeyControlScannerFixtures::AnonymousMixinHost::OWN_LINE], entry.instance_methods[:own]
  end

  def test_methods_of_anonymous_mixins_are_recorded_apart
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::AnonymousMixinHost")
    assert_equal %i[included_anonymously own prepended_anonymously],
      entry.anonymous_mixin_methods.fetch(:instance_method).map(&:first).sort
    assert_equal [:extended_anonymously], entry.anonymous_mixin_methods.fetch(:singleton_method).map(&:first)
  end

  def test_named_modules_mixed_in_through_an_anonymous_one_belong_to_the_host
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::AnonymousMixinHost")
    assert_equal ["MonkeyControlScannerFixtures::Mixin"], entry.ancestors
  end

  def test_captures_undefined_methods_that_hide_an_inherited_definition
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::Undefining")
    assert_equal({instance_method: [:frozen?], singleton_method: [:allocate]}, entry.undefined_methods)
  end

  def test_captures_the_named_method_resolution_order
    order = @snapshot.classes.fetch("MonkeyControlScannerFixtures::Undefining").resolution_order
    assert_equal [["MonkeyControlScannerFixtures::Undefining", :instance_method], ["Object", :instance_method]],
      order.fetch(:instance_method).first(2)
    assert_equal [["Kernel", :instance_method], ["BasicObject", :instance_method]], order.fetch(:instance_method).last(2)
    assert_equal [["MonkeyControlScannerFixtures::Undefining", :singleton_method], ["Object", :singleton_method],
      ["BasicObject", :singleton_method], ["Class", :instance_method], ["Module", :instance_method]],
      order.fetch(:singleton_method).first(5)
  end

  def test_captures_private_singleton_methods
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::Plain")
    assert_includes entry.singleton_methods.keys, :private_class_method_example
  end

  def test_records_visibility_without_changing_method_locations
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::Plain")
    assert_equal :public, entry.method_visibilities.fetch(:instance_method).fetch(:regular_method)
    assert_equal :private, entry.method_visibilities.fetch(:singleton_method).fetch(:private_class_method_example)
  end

  def test_visibility_of_inherited_methods_is_an_override_not_a_definition
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::VisibilityChild")
    fixture = ->(name, type = :instance_method) { ["MonkeyControlScannerFixtures::#{name}", type] }
    assert_equal({
      instance_method: {
        inherited_method: [fixture["VisibilityMiddle"], fixture["VisibilityParent"]],
        mixin_method: [fixture["VisibilityMixin"]],
        host_mixin_method: [fixture["VisibilityHostMixin"]],
        repeated_method: [fixture["VisibilityRepeatedMixin"]],
        deep_method: [fixture["VisibilityDeepMixin"]],
        aliased_method: [fixture["VisibilityParent"]]
      },
      singleton_method: {inherited_class_method: [fixture["VisibilityParent", :singleton_method]]}
    }, entry.visibility_overrides)
    assert_equal [:overridden_method], entry.instance_methods.keys
    refute_includes entry.singleton_methods.keys, :inherited_class_method
    assert_equal :private, entry.method_visibilities.fetch(:instance_method).fetch(:inherited_method)
    assert_equal :private, entry.method_visibilities.fetch(:singleton_method).fetch(:inherited_class_method)
  end

  def test_direct_prepend_of_a_module_also_included_transitively_is_kept
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::IncludesAndPrepends")
    assert_equal %w[MonkeyControlScannerFixtures::Mixin MonkeyControlScannerFixtures::IncludesMixin], entry.ancestors
  end

  def test_every_anonymous_definition_is_kept_even_when_shadowed
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::ShadowedAnonymousMixins")
    assert_equal [:shadowed, :shadowed], entry.anonymous_mixin_methods.fetch(:instance_method).map(&:first)
  end

  def test_a_module_both_included_and_prepended_is_listed_once
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::IncludesAndPrependsTheSame")
    assert_equal ["MonkeyControlScannerFixtures::Mixin"], entry.ancestors
  end

  def test_global_objects_are_scanned_under_their_label
    snapshot = MonkeyControl::Scanner.new(global_objects: {"GLOBAL" => -> { MonkeyControlScannerFixtures::GLOBAL }}).call
    entry = snapshot.classes.fetch("GLOBAL")

    assert_equal [__FILE__, MonkeyControlScannerFixtures::GLOBAL_LINE], entry.singleton_methods[:added]
    assert_equal ["MonkeyControlScannerFixtures::Mixin"], entry.singleton_ancestors
    assert_equal [:extended_anonymously], entry.anonymous_mixin_methods.fetch(:singleton_method).map(&:first)
    assert_empty entry.instance_methods
    assert_empty entry.ancestors
    assert_equal({singleton_method: [:frozen?]}, entry.undefined_methods)
    assert_equal({singleton_method: {to_s: [["Kernel", :instance_method]]}}, entry.visibility_overrides)
    assert_equal :private, entry.method_visibilities.fetch(:singleton_method).fetch(:to_s)
    refute_includes entry.singleton_methods.keys, :to_s
    assert_equal [["GLOBAL", :singleton_method], ["MonkeyControlScannerFixtures::Mixin", :instance_method], ["Object", :instance_method]],
      entry.resolution_order.fetch(:singleton_method).first(3)
  end

  def test_well_known_global_objects_are_scanned_by_default
    assert_equal %w[ARGF ARGV ENV STDERR STDIN STDOUT main],
      MonkeyControl::Scanner::GLOBAL_OBJECTS.keys.select { |label| @snapshot.classes.key?(label) }.sort
    assert_includes @snapshot.classes.fetch("ENV").singleton_methods.keys, :fetch
  end
end
