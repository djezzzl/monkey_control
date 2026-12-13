# frozen_string_literal: true

require "test_helper"

class MonkeyControl::GemspecTest < Minitest::Test
  def test_package_contains_runtime_assets_without_development_files
    root = File.expand_path("../..", __dir__)
    spec = Gem::Specification.load(File.join(root, "monkey_control.gemspec"))

    %w[
      exe/monkey_control
      lib/monkey_control/bundle_setup.rb
      lib/tasks/monkey_control.rake
      lib/monkey_control/baselines/ruby-4.0.yml
      lib/monkey_control/baselines/ruby-4.0-rails-8.1.yml
    ].each { |path| assert_includes spec.files, path }

    development_files = spec.files.grep(
      %r{\A(?:Rakefile\z|AGENTS\.md\z|Gemfile|bin/|test/|docs/|config/|script/|provenance/|\.github/|\.standard\.yml|\.gitignore)}
    )
    assert_empty development_files
  end

  def test_package_excludes_readme_and_docs_but_keeps_license
    spec = Gem::Specification.load(File.expand_path("../../monkey_control.gemspec", __dir__))

    refute_includes spec.files, "README.md"
    assert_empty spec.files.grep(%r{\Adocs/})
    assert_includes spec.files, "LICENSE.txt"
  end

  # RubyGems warns at build time when two metadata URIs repeat.
  def test_metadata_uris_are_distinct
    spec = Gem::Specification.load(File.expand_path("../../monkey_control.gemspec", __dir__))
    uris = spec.metadata.select { |key, _| key.end_with?("_uri") }.values
    assert_equal uris.uniq, uris
  end

  def test_publishing_requires_mfa
    spec = Gem::Specification.load(File.expand_path("../../monkey_control.gemspec", __dir__))
    assert_equal "true", spec.metadata["rubygems_mfa_required"]
  end
end
