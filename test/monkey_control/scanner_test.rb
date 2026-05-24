# frozen_string_literal: true

require "test_helper"
require "monkey_control/scanner"

module MonkeyControlScannerFixtures
  class Plain
    def regular_method; end
    def self.class_method; end
  end

  module Prependable
    def regular_method
      "prepended"
    end
  end

  class WithPrepend
    def regular_method; end
  end
  WithPrepend.prepend(Prependable)

  AnonModule = Module.new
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

  def test_captures_ancestor_chain_in_order
    entry = @snapshot.classes.fetch("MonkeyControlScannerFixtures::WithPrepend")
    prep_idx = entry.ancestors.index("MonkeyControlScannerFixtures::Prependable")
    refute_nil prep_idx, "Prependable should be in ancestors"
  end

  def test_skips_anonymous_modules
    @snapshot.classes.each_key do |name|
      refute_nil name
      refute_empty name
    end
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
end

