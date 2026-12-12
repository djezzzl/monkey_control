# frozen_string_literal: true

require "test_helper"
require "monkey_control/config"
require "tmpdir"
require "fileutils"

class MonkeyControl::ConfigTest < Minitest::Test
  def setup
    @tmpdir = Dir.mktmpdir
    @path = File.join(@tmpdir, ".monkey_control.yml")
  end

  def teardown
    FileUtils.remove_entry(@tmpdir)
  end

  def test_loads_defaults_when_file_minimal
    File.write(@path, "preset: rails\nbootstrap: rails\n")
    config = MonkeyControl::Config.load(@path)

    assert_equal "rails", config.preset
    assert_equal "rails", config.bootstrap
    assert_equal [], config.require_paths
    assert_equal [], config.exclude_gems
    assert_equal true, config.strict
    assert_equal false, config.strict_todo
  end

  def test_loads_full_config
    File.write(@path, <<~YAML)
      preset: ruby
      bootstrap: bundler
      require_paths:
        - ./lib/my_app
      watch:
        exclude_gems:
          - some_gem
      strict: false
      strict_todo: true
    YAML

    config = MonkeyControl::Config.load(@path)
    assert_equal "ruby", config.preset
    assert_equal "bundler", config.bootstrap
    assert_equal ["./lib/my_app"], config.require_paths
    assert_equal ["some_gem"], config.exclude_gems
    assert_equal false, config.strict
    assert_equal true, config.strict_todo
  end

  def test_raises_on_missing_file
    err = assert_raises(MonkeyControl::ConfigError) do
      MonkeyControl::Config.load(File.join(@tmpdir, "nonexistent.yml"))
    end
    assert_match(/run `monkey_control init --preset PRESET` \(PRESET is one of: \w+(, \w+)+\)/, err.message)
  end

  def test_raises_on_malformed_yaml
    File.write(@path, "preset: [unclosed")
    assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Config.load(@path) }
  end

  def test_rejects_malformed_shapes_and_unsafe_yaml_as_config_errors
    {
      "[]\n" => /expected a mapping/,
      "false\n" => /expected a mapping/,
      "watch: true\n" => /Invalid watch true/,
      "--- !ruby/object:Object {}\n" => /Malformed \.monkey_control\.yml/,
      "require_paths: {a: 1}\n" => /Invalid require_paths/,
      "watch:\n  exclude_gems: [1]\n" => /Invalid watch\.exclude_gems/
    }.each do |yaml, message|
      File.write(@path, yaml)
      err = assert_raises(MonkeyControl::ConfigError, yaml) { MonkeyControl::Config.load(@path) }
      assert_match message, err.message
    end
  end

  def test_validates_preset
    File.write(@path, "preset: core\nbootstrap: rails\n")
    err = assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Config.load(@path) }
    assert_includes err.message, 'Invalid preset "core"'
    assert_includes err.message, "ruby"
  end

  def test_defaults_to_ruby_when_preset_is_omitted
    File.write(@path, "bootstrap: bundler\n")

    assert_equal "ruby", MonkeyControl::Config.load(@path).preset
  end

  def test_rejects_non_boolean_strict_settings
    ["strict:\n", "strict_todo: yes please\n"].each do |yaml|
      File.write(@path, yaml)
      err = assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Config.load(@path) }
      assert_match(/true or false/, err.message)
    end
  end

  def test_validates_bootstrap
    File.write(@path, "preset: ruby\nbootstrap: invalid\n")
    err = assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Config.load(@path) }
    assert_match(/bootstrap/i, err.message)
  end

  def test_change_tracking_is_opt_in_and_requires_booleans
    config = MonkeyControl::Config.new({})
    assert_equal false, config.track_changes
    assert_equal false, config.strict_changes
    %w[track_changes strict_changes].each do |key|
      [nil, "true", 1, []].each do |invalid|
        assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Config.new(key => invalid) }
      end
      assert MonkeyControl::Config.new(key => true).public_send(key)
    end
  end

  def test_stale_strictness_is_opt_in_and_requires_a_boolean
    assert_equal false, MonkeyControl::Config.new({}).strict_stale
    assert MonkeyControl::Config.new("strict_stale" => true).strict_stale
    [nil, "true", 1].each do |invalid|
      assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Config.new("strict_stale" => invalid) }
    end
  end
end
