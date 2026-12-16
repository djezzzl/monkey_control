# frozen_string_literal: true

require "date"
require "json"
require "net/http"
require "open3"
require "rubygems"

# Maintainer tooling only; not shipped in the gem.
class Release
  class Error < StandardError; end

  VERSION_PATTERN = /(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)/
  INITIAL_NOTICE = "Initial v1 scope, with source version 0.1.0. No release has been published."
  INSTALLATION = <<~TEXT
    ## Installation

    Add to your application's Gemfile:

    ```ruby
    gem "monkey_control"
    ```

    Then run `bundle install`.

    For unreleased development code, use
    `gem "monkey_control", git: "https://github.com/djezzzl/monkey_control", branch: "master"`
    or a local `path:` dependency instead.

  TEXT

  def initialize(root = File.expand_path("..", __dir__), today: Date.today)
    @root = root
    @today = today
  end

  def next_version(request)
    current = version
    if %w[patch minor major].include?(request)
      parts = current.split(".").map(&:to_i)
      index = {"major" => 0, "minor" => 1, "patch" => 2}.fetch(request)
      parts[index] += 1
      ((index + 1)..2).each { |i| parts[i] = 0 }
      parts.join(".")
    else
      validate_version!(request)
      request
    end
  end

  def prepare(request)
    target = next_version(request)
    current = version
    changelog = read("CHANGELOG.md")
    sections = sections(changelog)
    first_release = sections.length == 1
    increasing = Gem::Version.new(target) > Gem::Version.new(current)
    if !increasing && !(first_release && target == current)
      raise Error, "Version must increase (only the first release may keep #{current})"
    end
    raise Error, "Version already has a changelog section" if sections.any? { |s| s[:version] == target }

    notes = sections.first.fetch(:notes).delete_prefix(INITIAL_NOTICE).strip
    raise Error, "Unreleased notes are empty" if notes.empty?
    lock = updated_lock(current, target)
    readme = read("README.md")
    if first_release
      unless readme.match?(/^## Installation\n.*?(?=^## )/m)
        raise Error, "README installation section not found"
      end
      readme = readme.sub(/^## Installation\n.*?(?=^## )/m, INSTALLATION)
    end
    replacement = "## [Unreleased]\n\n## [#{target}] - #{@today.iso8601}\n\n#{notes}\n\n"
    changelog = changelog.sub(/^## \[Unreleased\]\n.*?(?=^## |\z)/m) { replacement }.rstrip + "\n"
    {
      "lib/monkey_control/version.rb" => read("lib/monkey_control/version.rb").sub("VERSION = \"#{current}\"", "VERSION = \"#{target}\""),
      "Gemfile.lock" => lock,
      "CHANGELOG.md" => changelog,
      "README.md" => readme
    }.each { |path, content| File.write(File.join(@root, path), content) }
    target
  end

  def verify(target)
    validate_version!(target)
    raise Error, "Expected #{target}, source version is #{version}" unless version == target
    updated_lock(target, target)
    sections = sections(read("CHANGELOG.md"))
    raise Error, "Unreleased work must be prepared in a release PR first" unless sections.first[:notes].empty?
    release = sections[1]
    unless release && release[:version] == target && !release[:notes].empty?
      raise Error, "Latest dated changelog section must be #{target} with release notes"
    end
    raise Error, "Release date is in the future" if Date.iso8601(release.fetch(:date)) > @today
    if read("README.md").match?(/MonkeyControl \*\*#{VERSION_PATTERN}\*\* is unreleased/o)
      raise Error, "README installation instructions still describe an unreleased gem"
    end
    "#{release.fetch(:notes)}\n"
  rescue Date::Error
    raise Error, "Invalid release date"
  end

  def available!(target)
    validate_version!(target)
    tags, status = Open3.capture2("git", "tag", "--list", "v#{target}", chdir: @root)
    raise Error, "Could not inspect release tags" unless status.success?
    raise Error, "Tag v#{target} already exists; inspect partial releases before retrying" unless tags.empty?

    uri = URI("https://rubygems.org/api/v1/versions/monkey_control.json")
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) { |http| http.get(uri.request_uri) }
    return if response.is_a?(Net::HTTPNotFound)
    raise Error, "RubyGems availability request failed: HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    versions = JSON.parse(response.body)
    unless versions.is_a?(Array) && versions.all? { |entry| entry.is_a?(Hash) && entry["number"].is_a?(String) }
      raise Error, "Invalid RubyGems versions response"
    end
    raise Error, "RubyGems version #{target} is already published" if versions.any? { |entry| entry["number"] == target }
  end

  private

  def read(path)
    File.read(File.join(@root, path))
  end

  def version
    versions = read("lib/monkey_control/version.rb").scan(/^\s*VERSION = "([^"]+)"$/).flatten
    unless versions.size == 1 && /\A#{VERSION_PATTERN}\z/o.match?(versions.first)
      raise Error, "Source must have exactly one stable x.y.z VERSION assignment"
    end
    versions.first
  end

  def validate_version!(target)
    raise Error, "Version must be patch, minor, major or a stable x.y.z version" unless /\A#{VERSION_PATTERN}\z/o.match?(target)
  end

  def updated_lock(current, target)
    lock = read("Gemfile.lock")
    specs = lock.scan(/^    monkey_control \(([^)]+)\)$/).flatten
    checksums = lock.scan(/^  monkey_control \(([^)]+)\)$/).flatten
    has_checksums = lock.match?(/^CHECKSUMS$/)
    if specs != [current] || (has_checksums && checksums != [current])
      raise Error, "Gemfile.lock must record monkey_control (#{current}) in PATH and, when present, CHECKSUMS"
    end
    lock = lock.sub("    monkey_control (#{current})", "    monkey_control (#{target})")
    has_checksums ? lock.sub(/^  monkey_control \([^)]+\)$/) { "  monkey_control (#{target})" } : lock
  end

  def sections(changelog)
    entries = changelog.scan(/^## ([^\n]+)(?:\n|\z)(.*?)(?=^## |\z)/m).map do |heading, body|
      if heading == "[Unreleased]"
        {version: "Unreleased", notes: body.strip}
      elsif (match = /\A\[(#{VERSION_PATTERN})\] - (\d{4}-\d{2}-\d{2})\z/o.match(heading))
        Date.iso8601(match[2])
        {version: match[1], date: match[2], notes: body.strip}
      else
        raise Error, "Invalid changelog heading: #{heading}"
      end
    end
    versions = entries.map { |s| s[:version] }
    unless versions.first == "Unreleased" && versions.uniq == versions
      raise Error, "Changelog must start with one Unreleased section and have unique versions"
    end
    entries
  rescue Date::Error
    raise Error, "Invalid changelog date"
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    command, target = ARGV
    raise Release::Error, "Usage: ruby script/release.rb prepare|verify|available VERSION" unless ARGV.length == 2
    release = Release.new
    case command
    when "prepare" then puts release.prepare(target)
    when "verify" then print release.verify(target)
    when "available" then release.available!(target)
    else raise Release::Error, "Unknown release command: #{command}"
    end
  rescue Release::Error, SystemCallError, JSON::ParserError, Timeout::Error, SocketError, OpenSSL::SSL::SSLError => e
    abort "Release error: #{e.message}"
  end
end
