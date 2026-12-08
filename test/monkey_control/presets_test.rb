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
    _, stderr = capture_io do
      path = @presets.find(preset: "rails", ruby: "3.3.2", rails: "7.2.1")
      assert_equal File.join(@baselines_dir, "ruby-3.3-rails-7.1.yml"), path
    end
    assert_includes stderr, "ruby-3.3-rails-7.1.yml"
    assert_includes stderr, "7.2"
  end

  def test_warns_about_older_core_minor_but_not_a_patch_version_difference
    _, stderr = capture_io { @presets.find(preset: "core", ruby: "3.5.0", rails: nil) }
    assert_includes stderr, "ruby-3.4.yml"
    assert_includes stderr, "3.5"
    assert_silent { @presets.find(preset: "core", ruby: "3.4.9", rails: "8.0.0") }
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
end
