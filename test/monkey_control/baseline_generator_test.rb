# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"
require "fileutils"
require "monkey_control/baseline_generator"

class MonkeyControl::BaselineGeneratorTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def test_task_generates_an_isolated_portable_ruby_baseline
    Dir.mktmpdir do |dir|
      output = File.join(dir, "baseline.yml")
      script = <<~RUBY
        require "rake"
        require "minitest"
        class Array
          def generator_parent_patch; end
        end
        load #{File.join(ROOT, "lib/tasks/monkey_control.rake").dump}
        ENV["OUTPUT"] = #{output.dump}
        Rake::Task["monkey_control:generate_baseline"].invoke
      RUBY
      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", script, chdir: ROOT)
      assert status.success?, stderr
      data = YAML.safe_load_file(output)
      assert_equal RUBY_VERSION, data.fetch("ruby")
      assert_nil data.fetch("rails")
      refute_empty data.fetch("entries")
      names = data["entries"].map { |entry| entry["name"] }
      refute_includes names, "generator_parent_patch"
      refute data["entries"].any? { |entry| entry["class"].start_with?("Minitest", "Rake") }
      %w[JSON to_yaml to_date parse].each { |name| assert_includes names, name }
      data["entries"].each do |entry|
        assert entry.key?("source_gem")
        location = entry.fetch("source_location")
        refute location&.first&.start_with?("/"), entry.inspect
      end
    end
  end

  def test_stock_library_profile_loads_tmpdir_in_the_isolated_worker
    require "monkey_control/baseline_generator/stock_libraries"
    Dir.mktmpdir do |dir|
      output = File.join(dir, "baseline.yml")
      File.write(File.join(dir, "Gemfile"), <<~RUBY + MonkeyControl::BaselineGenerator::StockLibraries.gemfile)
        source "https://rubygems.org"
        gem "monkey_control", path: #{ROOT.dump}
        gem "rake", require: false
      RUBY
      env = MonkeyControl::PristineRuby::CLEAN_ENV.merge(
        "BUNDLE_GEMFILE" => File.join(dir, "Gemfile"),
        "GEM_PATH" => (Gem.path + [Gem.default_dir]).uniq.join(File::PATH_SEPARATOR),
        "BUNDLE_PATH" => nil, "BUNDLE_DISABLE_SHARED_GEMS" => nil, "BUNDLE_IGNORE_CONFIG" => "1"
      )
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, Gem.bin_path("bundler", "bundle"),
        "lock", "--local", chdir: dir)
      assert status.success?, stderr
      script = <<~RUBY
        require "rake"
        load #{File.join(ROOT, "lib/tasks/monkey_control.rake").dump}
        ENV["OUTPUT"] = #{output.dump}
        ENV["STOCK_LIBRARIES"] = "true"
        Rake::Task["monkey_control:generate_baseline"].invoke
      RUBY
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", script, chdir: dir)
      assert status.success?, stderr
      identities = YAML.safe_load_file(output).fetch("entries").map do |entry|
        entry.values_at("class", "type", "name")
      end
      assert_includes identities, ["IO", "instance_method", "pathconf"]
    end
  end

  def test_stock_library_profile_rejects_an_unreviewed_ruby_minor
    require "monkey_control/baseline_generator/stock_libraries"
    error = assert_raises(MonkeyControl::ConfigError) do
      MonkeyControl::BaselineGenerator::StockLibraries.profile(ruby: "4.1.0")
    end
    assert_includes error.message, "No stock library profile for Ruby 4.1"
  end

  def test_stock_library_profile_cannot_be_combined_with_rails_boot
    Dir.mktmpdir do |dir|
      output = File.join(dir, "baseline.yml")
      File.write(output, "previous baseline")
      error = assert_raises(MonkeyControl::ConfigError) do
        MonkeyControl::BaselineGenerator.new.generate(output: output, bootstrap: "rails", stock_libraries: true)
      end
      assert_includes error.message, "BOOTSTRAP=bundler"
      assert_equal "previous baseline", File.read(output)
    end
  end

  def test_task_rejects_an_invalid_stock_library_selection_without_overwriting_output
    Dir.mktmpdir do |dir|
      output = File.join(dir, "baseline.yml")
      File.write(output, "previous baseline")
      script = <<~RUBY
        require "rake"
        load #{File.join(ROOT, "lib/tasks/monkey_control.rake").dump}
        ENV["OUTPUT"] = #{output.dump}
        ENV["STOCK_LIBRARIES"] = "typo"
        Rake::Task["monkey_control:generate_baseline"].invoke
      RUBY
      _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", script, chdir: ROOT)
      refute status.success?
      assert_includes stderr, "STOCK_LIBRARIES must be true or false"
      assert_equal "previous baseline", File.read(output)
    end
  end

  def test_rails_generation_eager_loads_without_approving_application_patches
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "config"))
      marker = File.join(dir, "eager_loaded")
      File.write(File.join(dir, "config/environment.rb"), <<~RUBY)
        module Rails
          def self.application = self
          def self.eager_load!
            File.write(#{marker.dump}, "yes")
          end
        end
        class Array
          def application_patch; end
        end
        class Integer
          undef_method :frozen?
          private :clamp
        end
      RUBY
      output = File.join(dir, "baseline.yml")
      env = {"BUNDLE_GEMFILE" => File.join(ROOT, "Gemfile")}
      script = <<~RUBY
        require #{File.join(ROOT, "lib/monkey_control/baseline_generator").dump}
        MonkeyControl::BaselineGenerator.new.generate(output: #{output.dump}, bootstrap: "rails")
      RUBY
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", script, chdir: dir)
      assert status.success?, stderr
      assert File.exist?(marker), "Rails application was not eager loaded"
      entries = YAML.safe_load_file(output).fetch("entries")
      refute entries.any? { |entry| entry["source_gem"] == "application" || entry["name"] == "application_patch" }
      # Removals and visibility changes are untraceable, so the clean boot
      # curates them as unknown.
      identities = entries.map { |entry| entry.values_at("class", "type", "name", "source_gem") }
      assert_includes identities, ["Integer", "removed_instance_method", "frozen?", "unknown"]
      assert_includes identities, ["Integer", "instance_method_visibility_private", "clamp", "unknown"]
    end
  end

  def test_bundler_generation_does_not_auto_require_a_third_party_patch
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "patcher/lib"))
      File.write(File.join(dir, "patcher/patcher.gemspec"), <<~RUBY)
        Gem::Specification.new do |s|
          s.name = "patcher"
          s.version = "1.0.0"
          s.summary = "fixture"
          s.authors = ["fixture"]
        end
      RUBY
      File.write(File.join(dir, "patcher/lib/patcher.rb"), "class Array; def third_party_patch; end; end\n")
      File.write(File.join(dir, "Gemfile"), <<~RUBY)
        source "https://rubygems.org"
        gem "monkey_control", path: #{ROOT.dump}
        gem "rake", require: false
        gem "patcher", path: "patcher"
      RUBY
      env = MonkeyControl::PristineRuby::CLEAN_ENV.merge("BUNDLE_GEMFILE" => File.join(dir, "Gemfile"))
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, Gem.bin_path("bundler", "bundle"),
        "lock", "--local", chdir: dir)
      assert status.success?, stderr
      output = File.join(dir, "baseline.yml")
      script = <<~RUBY
        require "bundler/setup"
        Bundler.require
        require "rake"
        load #{File.join(ROOT, "lib/tasks/monkey_control.rake").dump}
        ENV["OUTPUT"] = #{output.dump}
        Rake::Task["monkey_control:generate_baseline"].invoke
      RUBY
      _stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-e", script, chdir: dir)
      assert status.success?, stderr
      entries = YAML.safe_load_file(output).fetch("entries")
      refute entries.any? { |entry| entry["source_gem"] == "patcher" || entry["name"] == "third_party_patch" }

      File.write(File.join(dir, "patcher/lib/patcher.rb"), <<~RUBY)
        Array.class_eval("def eval_patch; end", "(eval at \#{__FILE__}:1)", 1)
        path = File.join(Gem.loaded_specs.fetch("patcher").extension_dir, "patch.rb")
        Array.class_eval("def extension_patch; end", path, 1)
      RUBY
      FileUtils.mkdir_p(File.join(dir, "config"))
      File.write(File.join(dir, "config/environment.rb"), "Bundler.require\n")
      _stdout, stderr, status = Open3.capture3(env.merge("BOOTSTRAP" => "rails"),
        RbConfig.ruby, "-e", script, chdir: dir)
      assert status.success?, stderr
      patch = YAML.safe_load_file(output).fetch("entries").find { |entry| entry["name"] == "eval_patch" }
      refute_nil patch
      assert_equal "patcher", patch["source_gem"]
      assert_equal ["(eval at gems/patcher-1.0.0/lib/patcher.rb:1)", 1], patch["source_location"]
      extension = YAML.safe_load_file(output).fetch("entries").find { |entry| entry["name"] == "extension_patch" }
      refute_nil extension
      assert_equal "patcher", extension["source_gem"]
      assert_equal ["extensions/patcher-1.0.0/patch.rb", 1], extension["source_location"]
    end
  end
end
