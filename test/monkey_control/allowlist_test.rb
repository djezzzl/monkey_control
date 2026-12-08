# frozen_string_literal: true

require "test_helper"
require "monkey_control/allowlist"
require "tmpdir"
require "fileutils"

class MonkeyControl::AllowlistTest < Minitest::Test
  def setup
    @tmpdir = Dir.mktmpdir
    @dir = File.join(@tmpdir, "allowed")
    FileUtils.mkdir_p(@dir)
  end

  def teardown
    FileUtils.remove_entry(@tmpdir)
  end

  def write_yaml(filename, body)
    File.write(File.join(@dir, filename), body)
  end

  def test_loads_empty_directory
    list = MonkeyControl::Allowlist.load(@dir)
    refute list.allowed?("String", :instance_method, :blank?, "activesupport")
  end

  def test_loads_single_gem_file
    write_yaml("activesupport.yml", <<~YAML)
      version: 1
      ruby: "3.4.0"
      rails: "8.0.0"
      generated_at: "2026-05-24T00:00:00Z"
      entries:
        - class: "String"
          type: instance_method
          name: blank?
          source_location: "activesupport-8.0/lib/blank.rb:24"
    YAML

    list = MonkeyControl::Allowlist.load(@dir)
    assert list.allowed?("String", :instance_method, :blank?, "activesupport")
    refute list.allowed?("String", :instance_method, :other, "activesupport")
    refute list.allowed?("String", :instance_method, :blank?, "other_gem")
  end

  def test_loads_multiple_gem_files
    write_yaml("activesupport.yml", <<~YAML)
      version: 1
      entries:
        - {class: "String", type: instance_method, name: blank?, source_location: "a"}
    YAML
    write_yaml("devise.yml", <<~YAML)
      version: 1
      entries:
        - {class: "ActiveRecord::Base", type: ancestor, name: "Devise::Models", source_location: "b"}
        - {class: "ActiveRecord::Base", type: singleton_ancestor, name: "Devise::Models::ClassMethods", source_location: "c"}
    YAML

    list = MonkeyControl::Allowlist.load(@dir)
    assert list.allowed?("String", :instance_method, :blank?, "activesupport")
    assert list.allowed?("ActiveRecord::Base", :ancestor, "Devise::Models", "devise")
    assert list.allowed?("ActiveRecord::Base", :singleton_ancestor, "Devise::Models::ClassMethods", "devise")
  end

  def test_save_atomically_writes_a_gem_file
    list = MonkeyControl::Allowlist.new
    list.add(
      gem: "devise",
      class_name: "ActiveRecord::Base",
      type: :ancestor,
      name: "Devise::Models",
      source_location: "/gems/devise-4.9/lib/models.rb:1"
    )
    list.save(@dir, ruby_version: "3.4.0", rails_version: "8.0.0")

    written = YAML.load_file(File.join(@dir, "devise.yml"))
    assert_equal 1, written["version"]
    assert_equal "3.4.0", written["ruby"]
    assert_equal "8.0.0", written["rails"]
    refute_nil written["generated_at"]
    assert_equal 1, written["entries"].length
    assert_equal "ActiveRecord::Base", written["entries"][0]["class"]
  end

  def test_load_then_add_then_save_round_trip
    write_yaml("activesupport.yml", <<~YAML)
      version: 1
      entries:
        - {class: "String", type: instance_method, name: blank?, source_location: "a"}
    YAML

    list = MonkeyControl::Allowlist.load(@dir)
    list.add(
      gem: "activesupport",
      class_name: "Array",
      type: :instance_method,
      name: :sum,
      source_location: "b"
    )
    list.save(@dir, ruby_version: "3.4.0", rails_version: nil)

    written = YAML.load_file(File.join(@dir, "activesupport.yml"))
    assert_equal 2, written["entries"].length
    assert_nil written["rails"] # rails is absent or null
  end

  def test_entries_for_gem
    write_yaml("devise.yml", <<~YAML)
      version: 1
      entries:
        - {class: "ActiveRecord::Base", type: ancestor, name: "Devise::Models", source_location: "x"}
        - {class: "User", type: instance_method, name: encrypt_password, source_location: "y"}
    YAML

    list = MonkeyControl::Allowlist.load(@dir)
    assert_equal 2, list.entries_for("devise").length
  end

  def test_raises_on_malformed_yaml
    write_yaml("broken.yml", "version: 1\nentries: [\n  not yaml")
    assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Allowlist.load(@dir) }
  end
end


