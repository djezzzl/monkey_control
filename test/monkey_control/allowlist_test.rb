# frozen_string_literal: true

require "test_helper"
require "monkey_control/allowlist"
require "tmpdir"
require "fileutils"
require "minitest/mock"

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

  def test_load_ignores_hidden_yaml_files
    write_yaml("activesupport.yml", "entries: []\n")
    write_yaml("._activesupport.yml", "not a decision file\n")
    File.symlink("missing-editor-buffer", File.join(@dir, ".#activesupport.yml"))

    list = MonkeyControl::Allowlist.load(@dir)
    assert_empty list.entries_for("activesupport")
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
          source_location: ["activesupport-8.0/lib/blank.rb", 24]
    YAML

    list = MonkeyControl::Allowlist.load(@dir)
    assert list.allowed?("String", :instance_method, :blank?, "activesupport")
    refute list.allowed?("String", :instance_method, :other, "activesupport")
    refute list.allowed?("String", :instance_method, :blank?, "other_gem")
  end

  def test_load_parses_each_file_once_and_keeps_its_runtime_metadata
    write_yaml("activesupport.yml", <<~YAML)
      version: 1
      ruby: "3.4.0"
      rails: "8.0.0"
      entries:
        - {class: "String", type: instance_method, name: blank?, source_location: ["a", 1]}
    YAML
    parses = 0
    original = YAML.method(:safe_load_file)
    counting = lambda do |*args, **kwargs|
      parses += 1
      original.call(*args, **kwargs)
    end

    list = YAML.stub(:safe_load_file, counting) { MonkeyControl::Allowlist.load(@dir) }

    assert_equal 1, parses
    assert list.runtime_compatible?("activesupport", ruby_version: "3.4.9", rails_version: "8.0.1")
    refute list.runtime_compatible?("activesupport", ruby_version: "3.4.9", rails_version: "8.1.0")
  end

  def test_loads_multiple_gem_files
    write_yaml("activesupport.yml", <<~YAML)
      version: 1
      entries:
        - {class: "String", type: instance_method, name: blank?, source_location: ["a", 1]}
    YAML
    write_yaml("devise.yml", <<~YAML)
      version: 1
      entries:
        - {class: "ActiveRecord::Base", type: ancestor, name: "Devise::Models", source_location: ["b", 1]}
        - {class: "ActiveRecord::Base", type: singleton_ancestor, name: "Devise::Models::ClassMethods", source_location: ["c", 1]}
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
      source_location: ["/gems/devise-4.9/lib/models.rb", 1]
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
        - {class: "String", type: instance_method, name: blank?, source_location: ["a", 1]}
    YAML

    list = MonkeyControl::Allowlist.load(@dir)
    list.add(
      gem: "activesupport",
      class_name: "Array",
      type: :instance_method,
      name: :sum,
      source_location: ["b", 1]
    )
    list.save(@dir, ruby_version: "3.4.0", rails_version: nil)

    written = YAML.load_file(File.join(@dir, "activesupport.yml"))
    assert_equal 2, written["entries"].length
    assert_nil written["rails"] # rails is absent or null
  end

  def test_save_leaves_unchanged_file_and_timestamp_untouched
    list = MonkeyControl::Allowlist.new
    list.add(gem: "devise", class_name: "User", type: :instance_method,
      name: :encrypt_password, source_location: ["devise/models.rb", 1])
    Time.stub(:now, Time.utc(2026, 1, 1)) do
      list.save(@dir, ruby_version: "3.4.0", rails_version: nil)
    end
    path = File.join(@dir, "devise.yml")
    original = File.binread(path)
    modified_at = Time.utc(2026, 1, 2)
    File.utime(modified_at, modified_at, path)

    Time.stub(:now, Time.utc(2026, 2, 1)) do
      MonkeyControl::Allowlist.load(@dir).save(@dir, ruby_version: "3.4.0", rails_version: nil)
    end

    assert_equal original, File.binread(path)
    assert_equal modified_at, File.mtime(path)
    refute File.exist?("#{path}.tmp")
  end

  def test_save_refreshes_only_the_changed_gem_timestamp
    list = MonkeyControl::Allowlist.new
    %w[devise activesupport].each do |gem|
      list.add(gem: gem, class_name: "String", type: :instance_method,
        name: :blank?, source_location: ["#{gem}/blank.rb", 1])
    end
    Time.stub(:now, Time.utc(2026, 1, 1)) do
      list.save(@dir, ruby_version: "3.4.0", rails_version: "8.0.0")
    end
    unchanged_path = File.join(@dir, "devise.yml")
    original = File.binread(unchanged_path)

    list.add(gem: "activesupport", class_name: "Array", type: :instance_method,
      name: :sum, source_location: ["activesupport/array.rb", 2])
    Time.stub(:now, Time.utc(2026, 2, 1)) do
      list.save(@dir, ruby_version: "3.4.0", rails_version: "8.0.0")
    end

    changed = YAML.safe_load_file(File.join(@dir, "activesupport.yml"))
    assert_equal "2026-02-01T00:00:00Z", changed["generated_at"]
    assert_equal 2, changed["entries"].size
    assert_equal original, File.binread(unchanged_path)
  end

  def test_save_preserves_unchanged_decisions_from_another_runtime
    list = MonkeyControl::Allowlist.new
    list.add(gem: "devise", class_name: "User", type: :ancestor,
      name: "Devise::Models", source_location: nil)
    Time.stub(:now, Time.utc(2026, 1, 1)) do
      list.save(@dir, ruby_version: "3.4.0", rails_version: nil)
    end

    [["3.4.1", nil], ["3.4.1", "8.0.0"]].each_with_index do |(ruby, rails), index|
      now = Time.utc(2026, 2, index + 1)
      Time.stub(:now, now) do
        list.save(@dir, ruby_version: ruby, rails_version: rails)
      end

      written = YAML.safe_load_file(File.join(@dir, "devise.yml"))
      assert_equal "2026-01-01T00:00:00Z", written["generated_at"]
      assert_equal "3.4.0", written["ruby"]
      assert_nil written["rails"]
    end
  end

  def test_save_detects_in_place_location_changes
    list = MonkeyControl::Allowlist.new
    location = [+"/old.rb", 1]
    list.add(gem: "patcher", class_name: "String", type: :instance_method, name: :patch, source_location: location)
    list.save(@dir, ruby_version: RUBY_VERSION, rails_version: nil)
    location.first.replace("/new.rb")
    list.save(@dir, ruby_version: RUBY_VERSION, rails_version: nil)

    written = YAML.safe_load_file(File.join(@dir, "patcher.yml"))
    assert_equal ["/new.rb", 1], written.fetch("entries").first.fetch("source_location")
  end

  def test_entries_for_gem
    write_yaml("devise.yml", <<~YAML)
      version: 1
      entries:
        - {class: "ActiveRecord::Base", type: ancestor, name: "Devise::Models", source_location: ["x", 1]}
        - {class: "User", type: instance_method, name: encrypt_password, source_location: ["y", 1]}
    YAML

    list = MonkeyControl::Allowlist.load(@dir)
    assert_equal 2, list.entries_for("devise").length
  end

  def test_added_approvals_match_only_their_full_identity
    list = MonkeyControl::Allowlist.new
    list.add(gem: "application", class_name: "String", type: :instance_method,
      name: :blank?, source_location: ["original.rb", 1])
    list.add(gem: "devise", class_name: "User", type: :ancestor,
      name: "Devise::Models", source_location: nil)

    assert list.allowed?("String", :instance_method, :blank?, "application")
    assert list.allowed?("User", :ancestor, "Devise::Models", "devise")
    refute list.allowed?("Array", :instance_method, :blank?, "application")
    refute list.allowed?("String", :singleton_method, :blank?, "application")
    refute list.allowed?("String", :instance_method, :other, "application")
    refute list.allowed?("String", :instance_method, :blank?, "devise")
    refute list.allowed?("String", :instance_method, "blank?", "application")
    refute list.allowed?("User", :ancestor, :"Devise::Models", "devise")
  end

  def test_duplicate_identities_preserve_entry_order_and_locations_after_loading_and_adding
    write_yaml("devise.yml", <<~YAML)
      version: 1
      entries:
        - {class: "User", type: instance_method, name: encrypt_password, source_location: ["old.rb", 1]}
        - {class: "User", type: instance_method, name: encrypt_password, source_location: ["new.rb", 2]}
    YAML
    list = MonkeyControl::Allowlist.load(@dir)
    list.add(gem: "devise", class_name: "User", type: :singleton_method,
      name: :encrypt_password, source_location: ["singleton.rb", 3])
    assert list.allowed?("User", :instance_method, :encrypt_password, "devise")
    assert list.allowed?("User", :singleton_method, :encrypt_password, "devise")

    list.save(@dir, ruby_version: "3.4.0", rails_version: nil)
    written = YAML.safe_load_file(File.join(@dir, "devise.yml"))
    assert_equal [["old.rb", 1], ["new.rb", 2], ["singleton.rb", 3]],
      written["entries"].map { |entry| entry["source_location"] }
    assert_equal [:instance_method, :instance_method, :singleton_method],
      list.entries_for("devise").map(&:type)
  end

  def test_added_identity_strings_are_owned_and_immutable
    class_name = +"User"
    name = +"Devise::Models"
    list = MonkeyControl::Allowlist.new
    list.add(gem: "devise", class_name: class_name, type: :ancestor, name: name, source_location: nil)
    class_name.replace("Other")
    name.replace("Other::Models")

    assert list.allowed?("User", :ancestor, "Devise::Models", "devise")
    entry = list.entries_for("devise").first
    assert_raises(FrozenError) { entry.name.replace("Other::Models") }
    assert_raises(FrozenError) { entry.class_name.replace("Other") }
  end

  def test_lookup_preserves_empty_source_buckets
    list = MonkeyControl::Allowlist.new
    refute list.allowed?("String", :instance_method, :blank?, "missing")
    assert_equal ["missing"], list.gems
    list.add(gem: "missing", class_name: "String", type: :instance_method,
      name: :blank?, source_location: nil)
    assert list.allowed?("String", :instance_method, :blank?, "missing")
  end

  def test_raises_on_malformed_yaml
    write_yaml("broken.yml", "version: 1\nentries: [\n  not yaml")
    assert_raises(MonkeyControl::ConfigError) { MonkeyControl::Allowlist.load(@dir) }
  end

  def test_implementation_metadata_round_trips_and_reapproval_replaces_identity
    list = MonkeyControl::Allowlist.new
    attributes = {gem: "application", class_name: "String", type: :instance_method, name: :sample}
    old = {"fingerprint" => "prism-ast-v1:#{"a" * 64}", "version" => nil, "location" => ["old.rb", 1]}
    current = old.merge("fingerprint" => "prism-ast-v1:#{"b" * 64}", "location" => ["new.rb", 2])
    list.add(**attributes, source_location: ["old.rb", 1], implementation: old)
    list.replace(**attributes, source_location: ["new.rb", 2], implementation: current)
    list.save(@dir, ruby_version: "3.4.0", rails_version: nil)
    loaded = MonkeyControl::Allowlist.load(@dir)
    assert_equal 1, loaded.entries_for("application").length
    assert_equal current, loaded.entry_for("String", :instance_method, :sample, "application").implementation
  end

  def test_malformed_optional_metadata_is_rejected
    [false, "digest", {}, {"fingerprint" => "not-a-fingerprint"},
      {"unavailable" => 1}, {"unavailable" => "missing", "location" => ["x.rb", "1"]}].each do |metadata|
      write_yaml("application.yml", {"version" => 1, "entries" => [
        {"class" => "String", "type" => "instance_method", "name" => "sample", "implementation" => metadata}
      ]}.to_yaml)
      assert_raises(MonkeyControl::ConfigError, metadata.inspect) { MonkeyControl::Allowlist.load(@dir) }
    end
  end

  def test_generated_method_metadata_round_trips_with_nonpositive_source_lines
    [0, -2].each do |line|
      generated = Module.new
      generated.module_eval("def sample; :generated; end", "template.erb", line) # standard:disable Style/EvalWithLocation
      location = generated.instance_method(:sample).source_location
      metadata = MonkeyControl::Implementation.new.capture(type: :instance_method, name: :sample,
        source: MonkeyControl::Source::APPLICATION, location: location)
      assert_equal line, location.last
      assert metadata["unavailable"]

      list = MonkeyControl::Allowlist.new
      list.add(gem: "application", class_name: "String", type: :instance_method,
        name: :sample, source_location: location, implementation: metadata)
      list.save(@dir, ruby_version: RUBY_VERSION, rails_version: nil)

      loaded = MonkeyControl::Allowlist.load(@dir)
      assert_equal metadata, loaded.entry_for("String", :instance_method, :sample, "application").implementation
    end
  end
end
