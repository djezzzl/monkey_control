# frozen_string_literal: true

require_relative "lib/monkey_control/version"

Gem::Specification.new do |spec|
  spec.name = "monkey_control"
  spec.version = MonkeyControl::VERSION
  spec.authors = ["djezzzl"]
  spec.email = ["djezzzl@users.noreply.github.com"]

  spec.summary = "Detect and control unwanted monkey patches in Ruby projects."
  spec.description = "MonkeyControl scans your loaded application, attributes every patch on watched classes to a source gem, and gates them behind a checked-in allowlist. Unexpected patches from gem upgrades fail CI before they reach production."
  spec.homepage = "https://github.com/djezzzl/monkey_control"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/master/CHANGELOG.md"

  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |f|
      (f == gemspec) ||
        f.start_with?(*%w[bin/ Gemfile .gitignore test/ .github/ .standard.yml docs/])
    end
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "thor", "~> 1.3"
end
