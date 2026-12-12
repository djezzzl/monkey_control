# frozen_string_literal: true

require "test_helper"
require "monkey_control/stale_decisions"

class MonkeyControl::StaleDecisionsTest < Minitest::Test
  def setup
    @allowlist = MonkeyControl::Allowlist.new
    @todo = MonkeyControl::Todolist.new
    @snapshot = MonkeyControl::Snapshot.new(classes: {"String" => nil, "OwnClass" => nil})
  end

  def add(gem, name, type: :instance_method, class_name: "String")
    @allowlist.add(gem: gem, class_name: class_name, type: type, name: name, source_location: nil)
  end

  def detect(patches: [], excluded: [])
    MonkeyControl::StaleDecisions.new(allowlist: @allowlist, todolist: @todo,
      snapshot: @snapshot, patches: patches, loaded_sources: %w[patcher application unknown ruby-stdlib],
      excluded_sources: excluded, ruby_version: RUBY_VERSION, rails_version: nil,
      owners: {"String" => MonkeyControl::Source::CORE, "OwnClass" => MonkeyControl::Source::APPLICATION})
  end

  def test_ignores_unobservable_sources_targets_and_exclusions
    add("patcher", :gone)
    add("unloaded", :gone)
    add("application", :gone, class_name: "OwnClass")
    add("patcher", :gone, class_name: "NotLoaded")
    add("unknown", :squeeze, type: :removed_instance_method)
    add("unknown", :squeeze, type: :instance_method_visibility_private)

    assert_equal [:gone], detect.warnings.map(&:name)
    assert_empty detect(excluded: ["patcher"]).warnings
  end

  def test_live_approval_and_todo_identities_include_mixins
    add("patcher", :live)
    add("patcher", "PatchModule", type: :ancestor)
    add("ruby-stdlib", :gone)
    @todo.add(class_name: "String", type: :singleton_method, name: :live,
      source_gem: "patcher", source_location: nil)
    patches = [
      MonkeyControl::Policy::Patch.new(class_name: "String", type: :instance_method, name: :live,
        source: MonkeyControl::Source.gem("patcher"), location: nil),
      MonkeyControl::Policy::Patch.new(class_name: "String", type: :ancestor, name: "PatchModule",
        source: MonkeyControl::Source.gem("patcher"), location: nil),
      MonkeyControl::Policy::Patch.new(class_name: "String", type: :singleton_method, name: :live,
        source: MonkeyControl::Source.gem("patcher"), location: nil)
    ]

    stale = detect(patches: patches)
    assert_equal ["ruby-stdlib"], stale.warnings.map(&:source_gem)
    assert_equal 1, stale.prune
    assert @allowlist.allowed?("String", :instance_method, :live, "patcher")
    assert @todo.present?("String", :singleton_method, :live, "patcher")
  end

  def test_respects_recorded_rails_version
    add("patcher", :gone)
    @allowlist.remember_file("patcher", {"rails" => "8.0.0"})
    assert_empty detect.warnings
  end
end
