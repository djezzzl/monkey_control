# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"

class ReleaseToolsTest < Minitest::Test
  def setup
    script = File.expand_path("../../script/release_tools.rb", __dir__)
    assert File.file?(script), "Release preparation helper is missing"
    require script
    @root = Dir.mktmpdir("release-tools")
    FileUtils.mkdir_p(File.join(@root, "lib/monkey_control"))
    File.write(File.join(@root, "lib/monkey_control/version.rb"), "module MonkeyControl\n  VERSION = \"0.1.0\"\nend\n")
    File.write(File.join(@root, "CHANGELOG.md"), "# Changelog\n\n## [Unreleased]\n\nInitial v1 scope, with source version 0.1.0. No release has been published.\n\n- Detect patches.\n")
    File.write(File.join(@root, "README.md"), "# MonkeyControl\n\n## Installation\n\nMonkeyControl **0.1.0** is unreleased.\n\n## Quick start\n\nRun init.\n")
    @tools = ReleaseTools.new(@root)
  end

  def teardown
    FileUtils.remove_entry(@root) if @root
  end

  def test_first_release_keeps_current_version_and_updates_notes_and_installation
    @tools.prepare("current", date: Date.new(2026, 12, 13))

    assert_equal "0.1.0", @tools.version
    assert_equal "- Detect patches.\n", @tools.notes
    assert_includes read("CHANGELOG.md"), "## [Unreleased]\n\n## [0.1.0] - 2026-12-13"
    refute_includes read("CHANGELOG.md"), "No release has been published"
    assert_includes read("README.md"), 'gem "monkey_control"'
    assert_includes read("README.md"), "## Quick start\n\nRun init."
  end

  def test_next_release_preserves_history_and_moves_only_unreleased_notes
    @tools.prepare("current")
    File.write(File.join(@root, "CHANGELOG.md"), read("CHANGELOG.md").sub("## [Unreleased]\n", "## [Unreleased]\n\n- New behavior.\n"))
    @tools.prepare("0.2.0")

    assert_equal "0.2.0", @tools.version
    assert_equal "- New behavior.\n", @tools.notes
    assert_includes read("CHANGELOG.md"), "## [0.1.0]"
  end

  def test_preparation_preserves_literal_backslashes_in_release_notes
    File.write(File.join(@root, "CHANGELOG.md"), "# Changelog\n\n## [Unreleased]\n\n- Preserve `\\1` and `\\&` examples.\n")
    @tools.prepare("current")
    assert_equal "- Preserve `\\1` and `\\&` examples.\n", @tools.notes
  end

  def test_invalid_or_older_versions_do_not_write_anything
    before = %w[CHANGELOG.md README.md lib/monkey_control/version.rb].to_h { |path| [path, read(path)] }
    ["v1.0.0", "1.0", "01.0.0", "1.0.0;echo bad", "0.0.9"].each do |version|
      assert_raises(ArgumentError) { @tools.prepare(version) }
      before.each { |path, content| assert_equal content, read(path) }
    end
  end

  def test_duplicate_or_empty_release_is_refused_without_changing_version
    @tools.prepare("current")
    assert_raises(ArgumentError) { @tools.prepare("current") }
    assert_raises(ArgumentError) { @tools.prepare("0.2.0") }
    assert_equal "0.1.0", @tools.version
  end

  def test_unprepared_checkout_is_not_a_release_candidate
    refute @tools.candidate?
    assert_raises(ArgumentError) { @tools.notes }
  end

  def test_changelog_edits_after_release_do_not_trigger_another_release
    before = read("CHANGELOG.md")
    @tools.prepare("current")
    assert @tools.candidate?(previous_changelog: before)
    refute @tools.candidate?(previous_changelog: read("CHANGELOG.md"))
  end

  def test_malformed_or_duplicate_release_heading_is_rejected
    @tools.prepare("current")
    content = read("CHANGELOG.md")
    File.write(File.join(@root, "CHANGELOG.md"), content.sub("2026", "9999").sub(/- \d{4}-\d{2}-\d{2}/, "- 2026-02-30"))
    assert_raises(ArgumentError) { @tools.notes }
    File.write(File.join(@root, "CHANGELOG.md"), content + "\n## [0.1.0] - 2026-12-13\n\n- Duplicate.\n")
    assert_raises(ArgumentError) { @tools.notes }
  end

  def test_release_recovery_never_republishes_and_requires_matching_tag
    @tools.prepare("current")
    assert_equal "publish", @tools.publish_mode(tag_sha: nil, head_sha: "abc", versions: [])
    assert_equal "publish", @tools.publish_mode(tag_sha: "abc", head_sha: "abc", versions: [])
    assert_equal "notes", @tools.publish_mode(tag_sha: "abc", head_sha: "abc", versions: ["0.1.0"])
    assert_raises(ArgumentError) { @tools.publish_mode(tag_sha: nil, head_sha: "abc", versions: ["0.1.0"]) }
    assert_raises(ArgumentError) { @tools.publish_mode(tag_sha: "def", head_sha: "abc", versions: []) }
    assert_raises(ArgumentError) { @tools.publish_mode(tag_sha: "def", head_sha: "abc", versions: ["0.1.0"]) }
  end

  private

  def read(path)
    File.read(File.join(@root, path))
  end
end
