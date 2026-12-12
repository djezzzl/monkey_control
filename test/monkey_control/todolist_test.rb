# frozen_string_literal: true

require "test_helper"
require "monkey_control/todolist"
require "tmpdir"
require "fileutils"

class MonkeyControl::TodolistTest < Minitest::Test
  def setup
    @tmpdir = Dir.mktmpdir
    @path = File.join(@tmpdir, "todo.yml")
  end

  def teardown
    FileUtils.remove_entry(@tmpdir)
  end

  def test_loads_missing_file_as_empty
    todo = MonkeyControl::Todolist.load(@path)
    refute todo.present?("String", :instance_method, :blank?, "activesupport")
    assert_empty todo.entries
  end

  def test_save_detects_in_place_location_changes_and_preserves_no_op
    todo = MonkeyControl::Todolist.new
    location = [+"/old.rb", 1]
    todo.add(class_name: "String", type: :instance_method, name: :patch,
      source_gem: "patcher", source_location: location)
    todo.save(@path)
    location.first.replace("/new.rb")
    todo.save(@path)
    assert_equal ["/new.rb", 1], YAML.safe_load_file(@path).fetch("entries").first.fetch("source_location")
    original = File.read(@path)
    modified_at = Time.utc(2026, 1, 1)
    File.utime(modified_at, modified_at, @path)
    MonkeyControl::Todolist.load(@path).save(@path)
    assert_equal original, File.read(@path)
    assert_equal modified_at, File.mtime(@path)
  end

  def test_rejects_entries_missing_required_fields
    File.write(@path, "version: 1\nentries:\n  - {class: String, type: instance_method, name: blank?}\n")

    error = assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Todolist.load(@path) }
    assert_includes error.message, "entry 1 must be a mapping with class, type, name, source_gem"
  end

  def test_loads_existing_file
    File.write(@path, <<~YAML)
      version: 1
      entries:
        - class: "String"
          type: instance_method
          name: blank?
          source_gem: activesupport
          source_location: ["/x.rb", 1]
          added_at: "2026-05-24T00:00:00Z"
    YAML

    todo = MonkeyControl::Todolist.load(@path)
    assert todo.present?("String", :instance_method, :blank?, "activesupport")
    refute todo.present?("String", :instance_method, :other, "activesupport")
  end

  def test_add_and_save
    todo = MonkeyControl::Todolist.load(@path)
    todo.add(
      class_name: "String",
      type: :instance_method,
      name: :blank?,
      source_gem: "activesupport",
      source_location: ["/x.rb", 1]
    )
    todo.save(@path)

    loaded = YAML.load_file(@path)
    assert_equal 1, loaded["entries"].length
    refute_nil loaded["entries"][0]["added_at"]
  end

  def test_add_preserves_existing_added_at_on_round_trip
    earlier = "2025-01-01T00:00:00Z"
    File.write(@path, <<~YAML)
      version: 1
      entries:
        - {class: "X", type: instance_method, name: y, source_gem: g, source_location: ["/x", 1], added_at: "#{earlier}"}
    YAML

    todo = MonkeyControl::Todolist.load(@path)
    todo.save(@path)
    loaded = YAML.load_file(@path)
    assert_equal earlier, loaded["entries"][0]["added_at"]
  end

  def test_identity_is_class_type_name_and_source_gem_only
    todo = MonkeyControl::Todolist.new
    todo.add(class_name: "String", type: :instance_method, name: :blank?,
      source_gem: "activesupport", source_location: ["a.rb", 1], added_at: "t1")
    todo.add(class_name: "String", type: :instance_method, name: :blank?,
      source_gem: "activesupport", source_location: ["b.rb", 2], added_at: "t2")
    todo.add(class_name: "User", type: :ancestor, name: "Devise::Models",
      source_gem: "devise", source_location: nil)

    assert_equal [[["a.rb", 1], "t1"]], todo.entries.select { |e| e.class_name == "String" }.map { |e| [e.source_location, e.added_at] }
    assert todo.present?("String", :instance_method, :blank?, "activesupport")
    assert todo.present?("User", :ancestor, "Devise::Models", "devise")
    refute todo.present?("Array", :instance_method, :blank?, "activesupport")
    refute todo.present?("String", :singleton_method, :blank?, "activesupport")
    refute todo.present?("String", :instance_method, :present?, "activesupport")
    refute todo.present?("String", :instance_method, :blank?, "rails")
    refute todo.present?("String", :instance_method, "blank?", "activesupport")
    refute todo.present?("User", :ancestor, :"Devise::Models", "devise")
  end

  def test_mutating_caller_strings_after_add_does_not_break_lookups
    class_name = +"String"
    name = +"Devise::Models"
    source_gem = +"devise"
    todo = MonkeyControl::Todolist.new
    todo.add(class_name: class_name, type: :ancestor, name: name, source_gem: source_gem, source_location: nil)
    class_name << "X"
    name << "X"
    source_gem << "X"

    assert todo.present?("String", :ancestor, "Devise::Models", "devise")
    todo.remove("String", :ancestor, "Devise::Models", "devise")
    assert_empty todo.entries
  end

  def test_mutating_caller_strings_after_remove_still_removes_the_entry
    todo = MonkeyControl::Todolist.new
    todo.add(class_name: "String", type: :ancestor, name: "Devise::Models", source_gem: "devise", source_location: nil)
    class_name = +"String"
    name = +"Devise::Models"
    source_gem = +"devise"
    todo.remove(class_name, :ancestor, name, source_gem)
    class_name << "X"
    name << "X"
    source_gem << "X"

    refute todo.present?("String", :ancestor, "Devise::Models", "devise")
    assert_empty todo.entries
  end

  def test_remove_drops_loaded_duplicates_and_preserves_order_of_the_rest
    File.write(@path, <<~YAML)
      version: 1
      entries:
        - {class: "A", type: instance_method, name: x, source_gem: g, source_location: ["a", 1], added_at: "t1"}
        - {class: "B", type: instance_method, name: x, source_gem: g, source_location: ["b", 1], added_at: "t2"}
        - {class: "A", type: instance_method, name: x, source_gem: g, source_location: ["a", 2], added_at: "t3"}
        - {class: "C", type: instance_method, name: x, source_gem: g, source_location: ["c", 1], added_at: "t4"}
        - {class: "B", type: instance_method, name: x, source_gem: g, source_location: ["b", 2], added_at: "t5"}
    YAML
    todo = MonkeyControl::Todolist.load(@path)
    todo.remove("A", :instance_method, :x, "g")
    refute todo.present?("A", :instance_method, :x, "g")
    assert todo.present?("B", :instance_method, :x, "g")
    todo.save(@path)

    assert_equal [["b", 1], ["c", 1], ["b", 2]], YAML.load_file(@path)["entries"].map { |e| e["source_location"] }
  end

  def test_re_adding_a_removed_identity_keeps_the_new_entry_at_the_end
    todo = MonkeyControl::Todolist.new
    %w[A B C].each do |klass|
      todo.add(class_name: klass, type: :instance_method, name: :x, source_gem: "g", source_location: ["#{klass}", 1])
    end
    todo.remove("A", :instance_method, :x, "g")
    todo.remove("Missing", :instance_method, :x, "g")
    todo.add(class_name: "A", type: :instance_method, name: :x, source_gem: "g", source_location: ["A", 2])

    assert todo.present?("A", :instance_method, :x, "g")
    assert_equal [["B", 1], ["C", 1], ["A", 2]], todo.entries.map(&:source_location)
  end

  def test_entries_returns_a_snapshot_that_cannot_desynchronize_lookups
    todo = MonkeyControl::Todolist.new
    todo.add(class_name: "A", type: :instance_method, name: :x, source_gem: "g", source_location: nil)
    todo.entries.clear

    assert todo.present?("A", :instance_method, :x, "g")
    assert_equal 1, todo.entries.length
  end
end
