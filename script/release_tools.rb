# frozen_string_literal: true

require "date"
require "json"
require "net/http"
require "open3"
require "rubygems/package"

# Maintenance-only: excluded from the packaged gem.
class ReleaseTools
  VERSION_PATTERN = /(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)/

  def initialize(root = File.expand_path("..", __dir__))
    @root = root
  end

  def version
    content = read("lib/monkey_control/version.rb")
    matches = content.scan(/^\s*VERSION = "(#{VERSION_PATTERN})"$/o).flatten
    raise ArgumentError, "Expected one stable VERSION assignment" unless matches.size == 1
    matches.first
  end

  def prepare(requested, date: Date.today)
    current = version
    requested = current if requested == "current"
    unless /\A#{VERSION_PATTERN}\z/o.match?(requested) && Gem::Version.new(requested) >= Gem::Version.new(current)
      raise ArgumentError, "Use current or a stable X.Y.Z version not older than #{current}"
    end
    changelog = read("CHANGELOG.md")
    raise ArgumentError, "Version #{requested} already has release notes" if changelog.include?("## [#{requested}]")
    sections = changelog.scan(/^## \[Unreleased\]\n(.*?)(?=^## |\z)/m)
    raise ArgumentError, "Expected exactly one Unreleased section" unless sections.size == 1
    notes = sections.first.first.sub(/^Initial v1 scope, with source version 0\.1\.0\. No release has been published\.\n/, "").strip
    raise ArgumentError, "Unreleased notes are empty" if notes.empty?
    changelog = changelog.sub(/^## \[Unreleased\]\n.*?(?=^## |\z)/m) do
      "## [Unreleased]\n\n## [#{requested}] - #{date.iso8601}\n\n#{notes}\n\n"
    end
    source = read("lib/monkey_control/version.rb").sub(/VERSION = "#{VERSION_PATTERN}"/o, "VERSION = \"#{requested}\"")
    readme = read("README.md")
    if readme.include?("is unreleased")
      raise ArgumentError, "Expected Installation and Quick start README sections" unless /^## Installation\n.*?(?=^## Quick start\n)/m.match?(readme)
      readme = readme.sub(/^## Installation\n.*?(?=^## Quick start\n)/m, <<~INSTALL)
        ## Installation

        Add to your application's Gemfile:

        ```ruby
        gem "monkey_control"
        ```

        Then run `bundle install`. For development, optionally use
        `git: "https://github.com/djezzzl/monkey_control", branch: "master"` or
        `path: "../monkey_control"` instead.

      INSTALL
    end
    write("lib/monkey_control/version.rb", source)
    write("CHANGELOG.md", changelog)
    write("README.md", readme)
    requested
  end

  def candidate?(previous_changelog: "")
    heading = "## [#{version}]"
    read("CHANGELOG.md").include?(heading) && !previous_changelog.include?(heading)
  end

  def notes
    sections = read("CHANGELOG.md").scan(/^## \[#{Regexp.escape(version)}\] - (\d{4}-\d{2}-\d{2})\n(.*?)(?=^## |\z)/m)
    headings = read("CHANGELOG.md").scan(/^## \[#{Regexp.escape(version)}\]/)
    raise ArgumentError, "Expected one dated changelog section for #{version}" unless sections.size == 1 && headings.size == 1
    Date.iso8601(sections.first.first)
    content = sections.first.last.strip
    raise ArgumentError, "Release notes are empty" if content.empty?
    raise ArgumentError, "README still describes the gem as unreleased" if read("README.md").include?("is unreleased")
    "#{content}\n"
  end

  def publish_mode(tag_sha:, head_sha:, versions:)
    notes
    raise ArgumentError, "Tag v#{version} does not target the release commit" if tag_sha && tag_sha != head_sha
    if versions.include?(version)
      raise ArgumentError, "Version #{version} is published without a matching source tag" unless tag_sha
      "notes"
    else
      "publish"
    end
  end

  def registry_versions
    uri = URI("https://rubygems.org/api/v1/versions/monkey_control.json")
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) { |http| http.get(uri.request_uri) }
    return [] if response.code == "404"
    raise ArgumentError, "RubyGems lookup failed: HTTP #{response.code}" unless response.code == "200"
    entries = JSON.parse(response.body)
    unless entries.is_a?(Array) && entries.all? { |entry| entry.is_a?(Hash) && entry["number"].is_a?(String) }
      raise ArgumentError, "Malformed RubyGems versions response"
    end
    entries.map { |entry| entry.fetch("number") }
  end

  def state
    tag = "refs/tags/v#{version}"
    _, status = Open3.capture2e("git", "show-ref", "--verify", "--quiet", tag, chdir: @root)
    raise ArgumentError, "Cannot inspect release tag" unless [0, 1].include?(status.exitstatus)
    tag_sha = git("rev-list", "-n", "1", tag) if status.success?
    publish_mode(tag_sha: tag_sha, head_sha: git("rev-parse", "HEAD"), versions: registry_versions)
  end

  def verify_package
    spec = Gem::Package.new(File.join(@root, "pkg/monkey_control-#{version}.gem")).spec
    unless spec.name == "monkey_control" && spec.version.to_s == version && spec.license == "MIT" &&
        spec.required_ruby_version.to_s == ">= 3.3.0" && spec.metadata["rubygems_mfa_required"] == "true"
      raise ArgumentError, "Gem identity, license, Ruby requirement or MFA metadata mismatch"
    end
    forbidden = spec.files.grep(%r{\A(?:test/|\.github/|script/|docs/|provenance/|bin/|README\.md|AGENTS\.md|Gemfile|Rakefile|\.git)})
    raise ArgumentError, "Development files in gem: #{forbidden.join(", ")}" unless forbidden.empty?
    required = %w[exe/monkey_control LICENSE.txt CHANGELOG.md lib/tasks/monkey_control.rake] +
      Dir.glob("lib/monkey_control/baselines/*.yml", base: @root)
    missing = required - spec.files
    raise ArgumentError, "Missing packaged assets: #{missing.join(", ")}" unless missing.empty?
  end

  private

  def git(*args)
    output, status = Open3.capture2e("git", *args, chdir: @root)
    raise ArgumentError, "git #{args.join(" ")} failed: #{output}" unless status.success?
    output.strip
  end

  def read(path)
    File.read(File.join(@root, path))
  end

  def write(path, content)
    File.write(File.join(@root, path), content)
  end
end

if $PROGRAM_NAME == __FILE__
  tools = ReleaseTools.new
  begin
    command = ARGV.shift
    case command
    when "prepare"
      requested = ARGV.fetch(0)
      puts "version=#{tools.prepare(requested)}"
    when "candidate"
      previous = ""
      if ENV["BEFORE_SHA"] && ENV["BEFORE_SHA"] != "0" * 40
        previous, status = Open3.capture2e("git", "show", "#{ENV.fetch("BEFORE_SHA")}:CHANGELOG.md")
        raise ArgumentError, "Cannot read previous changelog: #{previous}" unless status.success?
      end
      puts "eligible=#{tools.candidate?(previous_changelog: previous)}"
      puts "version=#{tools.version}"
    when "verify"
      tools.notes
      puts "version=#{tools.version}"
    when "notes"
      print tools.notes
    when "state"
      puts "mode=#{tools.state}"
    when "package"
      tools.verify_package
    else
      raise ArgumentError, "Use prepare VERSION, candidate, verify, notes, state or package"
    end
  rescue ArgumentError, KeyError, JSON::ParserError, SystemCallError, Timeout::Error, SocketError => error
    abort "Release error: #{error.message}"
  end
end
