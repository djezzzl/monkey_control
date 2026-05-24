# frozen_string_literal: true

require "test_helper"
require "monkey_control/snapshot"

class MonkeyControl::SnapshotTest < Minitest::Test
  def test_builds_with_classes
    klass = MonkeyControl::Snapshot::ClassEntry.new(
      name: "String",
      ancestors: ["Comparable", "Object", "Kernel", "BasicObject"],
      instance_methods: {blank?: ["/path/blank.rb", 24]},
      singleton_methods: {}
    )
    snap = MonkeyControl::Snapshot.new(classes: {"String" => klass})

    assert_equal klass, snap.classes["String"]
    assert_predicate snap, :frozen?
    assert_predicate snap.classes, :frozen?
  end

  def test_class_entry_is_frozen
    klass = MonkeyControl::Snapshot::ClassEntry.new(
      name: "Foo",
      ancestors: ["Object"],
      instance_methods: {},
      singleton_methods: {}
    )

    assert_predicate klass, :frozen?
    assert_predicate klass.ancestors, :frozen?
    assert_predicate klass.instance_methods, :frozen?
  end

  def test_class_entry_equality
    a = MonkeyControl::Snapshot::ClassEntry.new(
      name: "Foo", ancestors: ["Object"],
      instance_methods: {}, singleton_methods: {}
    )
    b = MonkeyControl::Snapshot::ClassEntry.new(
      name: "Foo", ancestors: ["Object"],
      instance_methods: {}, singleton_methods: {}
    )

    assert_equal a, b
  end
end

