# frozen_string_literal: true

require "test_helper"

class MonkeyControl::PristineRubyTest < Minitest::Test
  def self.captured
    @captured ||= MonkeyControl::PristineRuby.capture
  end

  def pristine
    self.class.captured
  end

  def test_core_classes_are_defined
    assert pristine.defines?("Array")
    assert pristine.defines?("Comparable")
  end

  def test_classes_loaded_by_this_process_are_not
    refute pristine.defines?("Minitest::Test")
  end

  def test_native_core_method_matches_nil_location
    assert pristine.method?("String", :instance_method, :length, nil)
  end

  def test_redefined_or_added_methods_do_not_match
    refute pristine.method?("Array", :instance_method, :map, ["/gems/x/lib/x.rb", 1])
    refute pristine.method?("Array", :instance_method, :not_a_ruby_method, nil)
  end

  def test_natural_mixins
    assert pristine.mixin?("Object", :ancestor, "Kernel")
    refute pristine.mixin?("Object", :singleton_ancestor, "Kernel")
    refute pristine.mixin?("Array", :ancestor, "Comparable")
  end
end
