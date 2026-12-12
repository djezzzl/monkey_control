# frozen_string_literal: true

require "test_helper"
require "monkey_control/presets"
require "tmpdir"

class MonkeyControl::PresetsTest < Minitest::Test
  def setup
    @baselines_dir = File.join(FIXTURES_DIR, "baselines")
    @presets = MonkeyControl::Presets.new(baselines_dir: @baselines_dir)
  end

  def test_finds_exact_ruby_match
    path = @presets.find(preset: "ruby", ruby: "3.4.0", rails: nil)
    assert_equal File.join(@baselines_dir, "ruby-3.4.yml"), path
  end

  def test_old_core_preset_does_not_resolve_to_a_baseline
    error = assert_raises(MonkeyControl::ConfigError) do
      @presets.find(preset: "core", ruby: "3.4.0", rails: nil)
    end
    assert_includes error.message, 'Invalid preset "core"'
  end

  def test_ruby_preset_ignores_the_rails_version
    path = @presets.find(preset: "ruby", ruby: "3.4.0", rails: "8.0.0")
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

  def test_rails_never_falls_back_to_another_ruby_or_rails_series
    [["3.3.2", "7.2.1"], ["3.5.0", "8.0.0"], ["3.4.1", "8.1.0"]].each do |ruby, rails|
      err = assert_raises(MonkeyControl::BaselineNotFoundError) do
        @presets.find(preset: "rails", ruby: ruby, rails: rails)
      end
      assert_includes err.message, "Supported: Ruby 3.3 with Rails 7.1, Ruby 3.4 with Rails 8.0."
    end
  end

  def test_rails_preset_includes_the_matching_ruby_baseline
    Dir.mktmpdir do |dir|
      entry = ->(name) { {"class" => "String", "type" => "instance_method", "name" => name, "source_gem" => "x"} }
      File.write(File.join(dir, "ruby-3.4.yml"), {"version" => 1, "entries" => [entry.call("from_ruby")]}.to_yaml)
      File.write(File.join(dir, "ruby-3.4-rails-8.0.yml"), {"version" => 1, "entries" => [entry.call("from_rails")]}.to_yaml)
      list = MonkeyControl::Presets.new(baselines_dir: dir).allowlist(preset: "rails", ruby: "3.4.1", rails: "8.0.2")
      assert list.allowed?("String", :instance_method, :from_ruby, "x")
      assert list.allowed?("String", :instance_method, :from_rails, "x")
    end
  end

  def test_raises_baseline_not_found_when_no_candidates
    err = assert_raises(MonkeyControl::BaselineNotFoundError) do
      @presets.find(preset: "rails", ruby: "9.9.9", rails: "99.0.0")
    end
    assert_match(/baseline/i, err.message)
    assert_match(/--preset current/i, err.message)
  end

  def test_current_preset_returns_nil_path
    assert_nil @presets.find(preset: "current", ruby: "3.4.0", rails: "8.0.0")
  end

  def test_none_preset_returns_nil_path
    assert_nil @presets.find(preset: "none", ruby: "3.4.0", rails: "8.0.0")
  end

  def test_registered_directories_augment_bundled_baselines_without_duplicates
    registry = Class.new(MonkeyControl::Presets)
    registry.register_baselines_dir(@baselines_dir)
    registry.register_baselines_dir(File.join(@baselines_dir, "."))
    presets = registry.new

    assert_equal 1, presets.available.count(File.join(@baselines_dir, "ruby-3.4-rails-8.0.yml"))
    assert_equal File.join(@baselines_dir, "ruby-3.4-rails-8.0.yml"),
      presets.find(preset: "rails", ruby: "3.4.2", rails: "8.0.1")
    assert_equal File.join(MonkeyControl::Presets::DEFAULT_BASELINES_DIR, "ruby-4.0.yml"),
      presets.find(preset: "ruby", ruby: "4.0.10", rails: nil)

    isolated = registry.new(baselines_dir: MonkeyControl::Presets::DEFAULT_BASELINES_DIR)
    refute_includes isolated.available, File.join(@baselines_dir, "ruby-3.4-rails-8.0.yml")
  end

  def test_registration_order_breaks_equal_version_ties_without_affecting_best_match
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "ruby-3.4.yml"), "")
      File.write(File.join(dir, "ruby-3.5.yml"), "")
      registry = Class.new(MonkeyControl::Presets)
      registry.register_baselines_dir(@baselines_dir)
      registry.register_baselines_dir(dir)
      assert_equal File.join(@baselines_dir, "ruby-3.4.yml"),
        registry.new.find(preset: "ruby", ruby: "3.4.2", rails: nil)
      assert_equal File.join(dir, "ruby-3.5.yml"),
        registry.new.find(preset: "ruby", ruby: "3.5.0", rails: nil)
    end
  end

  def test_free_gem_ships_every_supported_rails_baseline
    names = MonkeyControl::Presets.new(baselines_dir: MonkeyControl::Presets::DEFAULT_BASELINES_DIR)
      .available.grep(/-rails-/).map { |path| File.basename(path) }
    expected = %w[3.3 3.4 4.0].product(%w[7.2 8.0 8.1]).map { |ruby, rails| "ruby-#{ruby}-rails-#{rails}.yml" }
    assert_equal expected.sort, names.sort
    names.each do |name|
      data = YAML.safe_load_file(File.join(MonkeyControl::Presets::DEFAULT_BASELINES_DIR, name))
      assert_equal name, "ruby-#{data.fetch("ruby")[/\A\d+\.\d+/]}-rails-#{data.fetch("rails")[/\A\d+\.\d+/]}.yml"
      refute_empty data.fetch("entries")
      data["entries"].each do |entry|
        refute_equal "application", entry.fetch("source_gem")
        refute entry.fetch("source_location")&.first&.start_with?("/")
      end
    end
  end

  def test_shipped_ruby_baselines_are_nonempty_and_portable
    presets = MonkeyControl::Presets.new
    [
      ["3.3.14", "ruby-3.3.yml"],
      ["3.4.13", "ruby-3.4.yml"],
      ["4.0.10", "ruby-4.0.yml"]
    ].each do |ruby, filename|
      path = presets.find(preset: "ruby", ruby: ruby, rails: nil)
      assert_equal filename, File.basename(path)
      data = YAML.safe_load_file(path)
      assert_equal ruby, data.fetch("ruby")
      assert_nil data.fetch("rails")
      refute_empty data.fetch("entries")
      data["entries"].each do |entry|
        assert_includes MonkeyControl::Violation::VALID_TYPES.map(&:to_s), entry.fetch("type")
        refute_empty entry.fetch("source_gem")
        refute entry.fetch("source_location")&.first&.start_with?("/")
      end
    end
  end

  def test_ruby_baseline_uses_the_observed_standard_and_native_source_keys
    path = MonkeyControl::Presets.new.find(preset: "ruby", ruby: "4.0.10", rails: nil)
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
