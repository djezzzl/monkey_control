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
    ].each { |path| assert_includes spec.files, path }

    development_files = spec.files.grep(
      %r{\A(?:Rakefile\z|AGENTS\.md\z|Gemfile|bin/|test/|docs/|config/|\.github/|\.standard\.yml|\.gitignore)}
    )
    assert_empty development_files
    assert_empty spec.files.grep(%r{\Alib/monkey_control/baselines/.*-rails-})
  end

  # README ships in the gem, so its relative links must point at packaged files.
  def test_readme_relative_links_resolve_inside_the_package
    root = File.expand_path("../..", __dir__)
    spec = Gem::Specification.load(File.join(root, "monkey_control.gemspec"))
    targets = File.read(File.join(root, "README.md")).scan(/\]\(([^)#]+)/).flatten.grep_v(%r{\A[a-z]+:})

    refute_empty targets
    assert_empty targets - spec.files
  end

  # RubyGems warns at build time when two metadata URIs repeat.
  def test_metadata_uris_are_distinct
    spec = Gem::Specification.load(File.expand_path("../../monkey_control.gemspec", __dir__))
    uris = spec.metadata.select { |key, _| key.end_with?("_uri") }.values
    assert_equal uris.uniq, uris
  end
end
