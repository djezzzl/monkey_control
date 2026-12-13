# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require_relative "../../script/release"

class MonkeyControl::ReleaseTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, "lib/monkey_control"))
    write("lib/monkey_control/version.rb", "# frozen_string_literal: true\nmodule MonkeyControl\n  VERSION = \"0.1.0\"\nend\n")
    write("Gemfile.lock", "PATH\n  remote: .\n  specs:\n    monkey_control (0.1.0)\n      thor (~> 1.3)\n\nCHECKSUMS\n  monkey_control (0.1.0)\n  thor (1.3.2) sha256=example\n")
    write("CHANGELOG.md", "# Changelog\n\n## [Unreleased]\n\nInitial v1 scope, with source version 0.1.0. No release has been published.\n\n- First feature.\n")
    write("README.md", "# MonkeyControl\n\n## Installation\n\nMonkeyControl **0.1.0** is unreleased; use GitHub.\n\n## Quick start\n\nKeep me.\n")
    @release = Release.new(@dir, today: Date.new(2026, 12, 13))
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def test_first_release_keeps_explicit_version_and_prepares_installation
    assert_equal "0.1.0", @release.prepare("0.1.0")
    assert_equal "- First feature.\n", @release.verify("0.1.0")
    assert_includes read("CHANGELOG.md"), "## [Unreleased]\n\n## [0.1.0] - 2026-12-13"
    refute_includes read("CHANGELOG.md"), "No release has been published"
    assert_includes read("README.md"), 'gem "monkey_control"'
    assert_includes read("README.md"), "## Quick start\n\nKeep me."
    assert_includes read("Gemfile.lock"), "monkey_control (0.1.0)"
  end

  def test_subsequent_release_bumps_version_and_lock_and_preserves_history
    @release.prepare("0.1.0")
    original_readme = read("README.md")
    write("CHANGELOG.md", read("CHANGELOG.md").sub("## [Unreleased]\n", "## [Unreleased]\n\n- Next feature.\n"))
    assert_equal "0.2.0", @release.prepare("minor")
    assert_includes read("lib/monkey_control/version.rb"), 'VERSION = "0.2.0"'
    assert_includes read("Gemfile.lock"), "monkey_control (0.2.0)"
    assert_includes read("Gemfile.lock"), "CHECKSUMS\n  monkey_control (0.2.0)\n"
    assert_includes read("Gemfile.lock"), "thor (1.3.2) sha256=example"
    assert_equal "- Next feature.\n", @release.verify("0.2.0")
    assert_includes read("CHANGELOG.md"), "## [0.1.0] - 2026-12-13"
    assert_equal original_readme, read("README.md")
  end

  def test_patch_and_major_requests
    {"patch" => "0.1.1", "major" => "1.0.0"}.each do |request, expected|
      assert_equal expected, @release.next_version(request)
    end
  end

  def test_invalid_or_nonincreasing_versions_do_not_write
    ["0.0.9", "v0.1.0", "01.2.3", "0.2.0.rc1", "$(touch bad)", "1.2.3\n"].each do |request|
      before = state
      assert_raises(Release::Error) { @release.prepare(request) }
      assert_equal before, state
    end
    @release.prepare("0.1.0")
    assert_raises(Release::Error) { @release.prepare("0.1.0") }
  end

  def test_empty_notes_or_bad_lock_do_not_partially_prepare
    write("Gemfile.lock", read("Gemfile.lock").sub("0.1.0", "0.0.9"))
    before = state
    assert_raises(Release::Error) { @release.prepare("patch") }
    assert_equal before, state
    write("Gemfile.lock", read("Gemfile.lock").sub("0.0.9", "0.1.0"))
    write("CHANGELOG.md", "# Changelog\n\n## [Unreleased]\n")
    before = state
    assert_raises(Release::Error) { @release.prepare("patch") }
    assert_equal before, state
  end

  def test_verify_and_prepare_reject_stale_or_missing_checksums_without_writes
    @release.prepare("0.1.0")
    original = read("Gemfile.lock")
    write("CHANGELOG.md", read("CHANGELOG.md").sub("## [Unreleased]\n", "## [Unreleased]\n\n- Next release.\n"))
    prepared = read("CHANGELOG.md")
    [original.sub("  monkey_control (0.1.0)\n  thor", "  monkey_control (0.0.9)\n  thor"),
      original.sub("  monkey_control (0.1.0)\n  thor", "  thor")].each do |lock|
      write("Gemfile.lock", lock)
      write("CHANGELOG.md", prepared.sub("\n- Next release.\n", ""))
      assert_raises(Release::Error) { @release.verify("0.1.0") }
      write("CHANGELOG.md", prepared)
      before = state
      assert_raises(Release::Error) { @release.prepare("patch") }
      assert_equal before, state
    end
  end

  def test_preparation_preserves_backslashes_in_notes_literally
    @release.prepare("0.1.0")
    notes = '- Preserve `C:\\\\path`, `\\&`, `\\0`, `\\1`, `\\\'` and `\\` exactly.'
    write("CHANGELOG.md", read("CHANGELOG.md").sub("## [Unreleased]\n") { "## [Unreleased]\n\n#{notes}\n" })
    @release.prepare("patch")
    assert_equal "#{notes}\n", @release.verify("0.1.1")
    assert_includes read("CHANGELOG.md"), "## [0.1.0] - 2026-12-13\n\n- First feature."
  end

  def test_verification_is_read_only_and_rejects_mismatches
    assert_raises(Release::Error) { @release.verify("0.1.0") }
    @release.prepare("0.1.0")
    before = state
    assert_equal "- First feature.\n", @release.verify("0.1.0")
    assert_equal before, state
    assert_raises(Release::Error) { @release.verify("0.1.1") }
    write("Gemfile.lock", read("Gemfile.lock").sub("0.1.0", "0.1.1"))
    assert_raises(Release::Error) { @release.verify("0.1.0") }
  end

  def test_verify_rejects_unreleased_installation_instructions
    @release.prepare("0.1.0")
    write("README.md", "# MonkeyControl\n\n## Installation\n\nMonkeyControl **0.1.0** is unreleased; use GitHub.\n")
    assert_raises(Release::Error) { @release.verify("0.1.0") }
  end

  def test_verify_rejects_ambiguous_source_version_assignments
    @release.prepare("0.1.0")
    write("lib/monkey_control/version.rb", read("lib/monkey_control/version.rb") + "VERSION = \"0.2.0\"\n")
    assert_raises(Release::Error) { @release.verify("0.1.0") }
  end

  def test_verify_rejects_new_unreleased_work_invalid_dates_and_duplicate_sections
    @release.prepare("0.1.0")
    original = read("CHANGELOG.md")
    [
      original.sub("## [Unreleased]", "## [Unreleased]\n\n- Not prepared."),
      original.sub("2026-12-13", "2026-02-31"),
      original.sub("2026-12-13", "2026-12-14"),
      original + "\n## [0.1.0] - 2026-12-13\n\n- Duplicate.\n",
      original + "\n## [Unreleased]",
      original + "\n## [0.1.0] - 2026-12-13",
      original + "\n## Invalid heading",
      original.sub("## [0.1.0]", "## [0.2.0]")
    ].each do |changelog|
      write("CHANGELOG.md", changelog)
      assert_raises(Release::Error) { @release.verify("0.1.0") }
    end
  end

  def test_available_rejects_existing_tags_and_published_versions
    status = Struct.new(:success?).new(true)
    Open3.stub(:capture2, ["v0.1.0\n", status]) do
      assert_raises(Release::Error) { @release.available!("0.1.0") }
    end
    response = Net::HTTPOK.new("1.1", "200", "OK")
    response.define_singleton_method(:body) { '[{"number":"0.1.0"}]' }
    with_registry(response) do
      assert_raises(Release::Error) { @release.available!("0.1.0") }
      assert_nil @release.available!("0.2.0")
    end
  end

  def test_available_accepts_missing_gem_but_fails_closed_on_registry_errors
    with_registry(Net::HTTPNotFound.new("1.1", "404", "Not Found")) do
      assert_nil @release.available!("0.1.0")
    end
    with_registry(Net::HTTPServiceUnavailable.new("1.1", "503", "Unavailable")) do
      assert_raises(Release::Error) { @release.available!("0.1.0") }
    end
    response = Net::HTTPOK.new("1.1", "200", "OK")
    response.define_singleton_method(:body) { '{"error":"unexpected"}' }
    with_registry(response) do
      assert_raises(Release::Error) { @release.available!("0.1.0") }
    end
  end

  private

  def with_registry(response, &block)
    status = Struct.new(:success?).new(true)
    Open3.stub(:capture2, ["", status]) do
      Net::HTTP.stub(:start, ->(*_args, **_options, &_request) { response }, &block)
    end
  end

  def write(path, content)
    File.write(File.join(@dir, path), content)
  end

  def read(path)
    File.read(File.join(@dir, path))
  end

  def state
    Dir.glob("**/*", base: @dir).select { |path| File.file?(File.join(@dir, path)) }.to_h { |path| [path, read(path)] }
  end
end
