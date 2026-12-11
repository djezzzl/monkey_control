# frozen_string_literal: true

require "test_helper"
require "monkey_control/presets"

class MonkeyControl::PresetsTest < Minitest::Test
  def setup
    @baselines_dir = File.join(FIXTURES_DIR, "baselines")
    @presets = MonkeyControl::Presets.new(baselines_dir: @baselines_dir)
  end

  def test_finds_exact_core_match
    path = @presets.find(preset: "core", ruby: "3.4.0", rails: nil)
    assert_equal File.join(@baselines_dir, "ruby-3.4.yml"), path
  end

  def test_core_preset_ignores_the_rails_version
    path = @presets.find(preset: "core", ruby: "3.4.0", rails: "8.0.0")
    assert_equal File.join(@baselines_dir, "ruby-3.4.yml"), path
  end

  def test_finds_exact_rails_match
    path = @presets.find(preset: "rails", ruby: "3.4.0", rails: "8.0.0")
    assert_equal File.join(@baselines_dir, "ruby-3.4-rails-8.0.yml"), path
  end

  def test_finds_minor_match_for_rails
    # 8.0.5 should match 8.0 file
    path = @presets.find(preset: "rails", ruby: "3.4.2", rails: "8.0.5")
    assert_equal File.join(@baselines_dir, "ruby-3.4-rails-8.0.yml"), path
  end

  def test_falls_back_to_nearest_when_no_exact_match
    # We have rails-7.1 and rails-8.0 but not 7.2 — closest minor under 7.2 is 7.1
    path = @presets.find(preset: "rails", ruby: "3.3.2", rails: "7.2.1")
    assert_equal File.join(@baselines_dir, "ruby-3.3-rails-7.1.yml"), path
  end

  def test_raises_baseline_not_found_when_no_candidates
    err = assert_raises(MonkeyControl::BaselineNotFoundError) do
      @presets.find(preset: "rails", ruby: "9.9.9", rails: "99.0.0")
    end
    assert_match(/baseline/i, err.message)
    assert_match(/--preset=current/i, err.message)
  end

  def test_current_preset_returns_nil_path
    assert_nil @presets.find(preset: "current", ruby: "3.4.0", rails: "8.0.0")
  end

  def test_shipped_current_runtime_baselines_are_nonempty_and_portable
    presets = MonkeyControl::Presets.new
    [
      ["3.3.14", nil, "ruby-3.3.yml"],
      ["3.4.13", nil, "ruby-3.4.yml"],
      ["4.0.10", nil, "ruby-4.0.yml"],
      ["4.0.10", "8.1.4.1", "ruby-4.0-rails-8.1.yml"]
    ].each do |ruby, rails, filename|
      path = presets.find(preset: rails ? "rails" : "core", ruby: ruby, rails: rails)
      assert_equal filename, File.basename(path)
      data = YAML.safe_load_file(path)
      assert_equal ruby, data.fetch("ruby")
      assert rails ? data.fetch("rails").start_with?("8.1.") : data.fetch("rails").nil?
      refute_empty data.fetch("entries")
      data["entries"].each do |entry|
        assert_includes MonkeyControl::Violation::VALID_TYPES.map(&:to_s), entry.fetch("type")
        refute_empty entry.fetch("source_gem")
        refute entry.fetch("source_location")&.first&.start_with?("/")
      end
    end
  end

  def test_core_snapshot_uses_the_observed_standard_and_native_source_keys
    path = MonkeyControl::Presets.new.find(preset: "core", ruby: "4.0.10", rails: nil)
    entries = YAML.safe_load_file(path).fetch("entries")
    [
      ["Kernel", "instance_method", "JSON", "ruby-stdlib"],
      ["Kernel", "instance_method", "require", "ruby-stdlib"],
      ["Object", "instance_method", "to_yaml", "ruby-stdlib"],
      ["Time", "instance_method", "to_date", "native-extension"],
      ["Time", "singleton_method", "parse", "ruby-stdlib"]
    ].each do |identity|
      assert entries.any? { |entry| entry.values_at("class", "type", "name", "source_gem") == identity }, identity.inspect
    end
  end
end
