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

  def test_loads_existing_file
    File.write(@path, <<~YAML)
      version: 1
      entries:
        - class: "String"
          type: instance_method
          name: blank?
          source_gem: activesupport
          source_location: "/x.rb:1"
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
      source_location: "/x.rb:1"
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
        - {class: "X", type: instance_method, name: y, source_gem: g, source_location: "/x:1", added_at: "#{earlier}"}
    YAML

    todo = MonkeyControl::Todolist.load(@path)
    todo.save(@path)
    loaded = YAML.load_file(@path)
    assert_equal earlier, loaded["entries"][0]["added_at"]
  end
end

