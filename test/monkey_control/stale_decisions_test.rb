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

  def test_preset_cleanup_preserves_excluded_and_other_runtime_decisions
    @allowlist.add(gem: "patcher", class_name: "String", type: :instance_method,
      name: :gone, source_location: nil, origin: "ruby")
    detect(excluded: ["patcher"]).cleanup_presets
    assert @allowlist.allowed?("String", :instance_method, :gone, "patcher")
    @allowlist.remember_file("patcher", {"ruby" => "0.0.0"})
    detect.cleanup_presets
    assert @allowlist.allowed?("String", :instance_method, :gone, "patcher")
  end

  def test_runtime_metadata_matches_by_major_minor
    add("patcher", :gone)
    major, minor, = RUBY_VERSION.split(".")
    @allowlist.remember_file("patcher", {"ruby" => "#{major}.#{minor}.999"})
    assert_equal [:gone], detect.warnings.map(&:name)
    @allowlist.remember_file("patcher", {"ruby" => "#{major}.#{minor.to_i + 1}.0"})
    assert_empty detect.warnings
    @allowlist.remember_file("patcher", {"ruby" => RUBY_VERSION, "rails" => "8.1.0"})
    assert_empty detect.warnings
  end

  def test_explicit_duplicate_is_not_suppressed_or_replaced_by_preset_cleanup
    @allowlist.add(gem: "patcher", class_name: "String", type: :instance_method,
      name: :gone, source_location: nil, origin: "ruby")
    add("patcher", :gone)
    @allowlist.add(gem: "patcher", class_name: "String", type: :instance_method,
      name: :gone, source_location: nil, origin: "explicit", implementation: {"fingerprint" => "manual"})
    stale = MonkeyControl::StaleDecisions.new(allowlist: @allowlist, todolist: @todo,
      snapshot: @snapshot, patches: [], loaded_sources: ["patcher"], excluded_sources: [],
      ruby_version: RUBY_VERSION, rails_version: nil, owners: {"String" => MonkeyControl::Source::CORE},
      preset: "ruby", baseline: @allowlist)
    assert_equal [:gone], stale.warnings.map(&:name)
    stale.cleanup_presets
    assert_equal 3, @allowlist.entries_for("patcher").length
    assert_equal "manual", @allowlist.entry_for("String", :instance_method, :gone, "patcher").implementation["fingerprint"]
  end

  # Baselines are generated without the mixin recorder, so with recording an
  # owner-made mixin is exempt and its preset approval matches no patch.
  def test_preset_mixin_approval_made_redundant_by_recording_is_not_stale
    @allowlist.add(gem: "ruby-stdlib", class_name: "String", type: :singleton_ancestor,
      name: "Forwardable", source_location: nil, origin: "ruby")
    @allowlist.add(gem: "ruby-stdlib", class_name: "String", type: :ancestor,
      name: "Singleton", source_location: nil)
    stale = MonkeyControl::StaleDecisions.new(allowlist: @allowlist, todolist: @todo,
      snapshot: @snapshot, patches: [], loaded_sources: ["ruby-stdlib"], excluded_sources: [],
      ruby_version: RUBY_VERSION, rails_version: nil, owners: {"String" => MonkeyControl::Source.gem("owner")},
      preset: "ruby", baseline: @allowlist)

    assert_empty stale.warnings
  end

  def test_manual_approval_matching_a_baseline_is_still_reported
    @allowlist.add(gem: "patcher", class_name: "String", type: :instance_method,
      name: :gone, source_location: nil, origin: "explicit")
    stale = MonkeyControl::StaleDecisions.new(allowlist: @allowlist, todolist: @todo,
      snapshot: @snapshot, patches: [], loaded_sources: ["patcher"], excluded_sources: [],
      ruby_version: RUBY_VERSION, rails_version: nil, owners: {"String" => MonkeyControl::Source::CORE},
      preset: "ruby", baseline: @allowlist)
    assert_equal [:gone], stale.warnings.map(&:name)
    stale.cleanup_presets
    assert @allowlist.allowed?("String", :instance_method, :gone, "patcher")
  end

  def test_preset_cleanup_honors_filters_and_migrates_used_legacy_entries
    add("patcher", :gone)
    add("patcher", :live)
    patch = MonkeyControl::Policy::Patch.new(class_name: "String", type: :instance_method,
      name: :live, source: MonkeyControl::Source.gem("patcher"), location: nil)
    stale = MonkeyControl::StaleDecisions.new(allowlist: @allowlist, todolist: @todo,
      snapshot: @snapshot, patches: [patch], loaded_sources: [], excluded_sources: [],
      ruby_version: RUBY_VERSION, rails_version: nil, owners: {"String" => MonkeyControl::Source::CORE},
      preset: "ruby", baseline: @allowlist)
    assert_empty stale.warnings
    stale.cleanup_presets(gem: "another_source")
    assert_equal 2, @allowlist.entries_for("patcher").length
    stale.cleanup_presets
    assert_equal [:live], @allowlist.entries_for("patcher").map(&:name)
    assert_equal "ruby", @allowlist.entries_for("patcher").first.origin
  end

  def test_missing_curated_baseline_preserves_unclassified_legacy_approvals
    add("patcher", :gone)
    stale = MonkeyControl::StaleDecisions.new(allowlist: @allowlist, todolist: @todo,
      snapshot: @snapshot, patches: [], loaded_sources: ["patcher"], excluded_sources: [],
      ruby_version: RUBY_VERSION, rails_version: nil, owners: {"String" => MonkeyControl::Source::CORE},
      preset: "rails", baseline: nil)
    assert_empty stale.warnings
    stale.cleanup_presets
    assert @allowlist.allowed?("String", :instance_method, :gone, "patcher")
  end

  def test_preset_cleanup_retains_an_unclassified_duplicate_without_a_baseline
    add("patcher", :gone)
    @allowlist.add(gem: "patcher", class_name: "String", type: :instance_method,
      name: :gone, source_location: nil, origin: "ruby")
    stale = MonkeyControl::StaleDecisions.new(allowlist: @allowlist, todolist: @todo,
      snapshot: @snapshot, patches: [], loaded_sources: ["patcher"], excluded_sources: [],
      ruby_version: RUBY_VERSION, rails_version: nil, owners: {"String" => MonkeyControl::Source::CORE},
      preset: "rails", baseline: nil)
    assert_empty stale.warnings
    stale.cleanup_presets
    assert_equal 1, @allowlist.entries_for("patcher").length
    assert_nil @allowlist.entry_for("String", :instance_method, :gone, "patcher").origin
    assert @allowlist.allowed?("String", :instance_method, :gone, "patcher")
  end

  def test_respects_recorded_rails_version
    add("patcher", :gone)
    @allowlist.remember_file("patcher", {"rails" => "8.0.0"})
    assert_empty detect.warnings
  end

  def test_false_runtime_metadata_is_not_a_missing_version
    add("patcher", :gone)
    %w[ruby rails].each do |key|
      @allowlist.remember_file("patcher", {key => false})
      assert_empty detect.warnings
    end
  end

  def test_uncertain_target_owners_are_not_eligible
    add("patcher", :gone)
    [MonkeyControl::Source::UNKNOWN, MonkeyControl::Source::NATIVE_EXTENSION].each do |owner|
      stale = MonkeyControl::StaleDecisions.new(allowlist: @allowlist, todolist: @todo,
        snapshot: @snapshot, patches: [], loaded_sources: ["patcher"], excluded_sources: [],
        ruby_version: RUBY_VERSION, rails_version: nil, owners: {"String" => owner})
      assert_empty stale.warnings
      assert_equal 0, stale.prune
      assert @allowlist.allowed?("String", :instance_method, :gone, "patcher")
    end
  end
end
