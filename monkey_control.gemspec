# frozen_string_literal: true

require_relative "lib/monkey_control/version"

Gem::Specification.new do |spec|
  spec.name = "monkey_control"
  spec.version = MonkeyControl::VERSION
  spec.authors = ["Evgenii Demin"]
  spec.email = ["lawliet.djez@gmail.com"]

  spec.summary = "Review and gate cross-source monkey patches in Ruby applications."
  spec.description = "MonkeyControl inspects loaded Ruby applications and compares method and mixin sources with class ownership. It reports unapproved patch identities from gems, application code, Ruby libraries, and native or unknown sources, with checked-in approvals, todo debt, and configurable CI gating."
  spec.homepage = "https://github.com/djezzzl/monkey_control"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3.0"

  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/master/CHANGELOG.md"
  spec.metadata["documentation_uri"] = "#{spec.homepage}/tree/master/docs"
  spec.metadata["rubygems_mfa_required"] = "true"

  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |f|
      (f == gemspec) ||
        f.start_with?(*%w[bin/ Gemfile Rakefile .gitignore test/ .github/ .standard.yml docs/ AGENTS.md script/ provenance/ README.md])
    end
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "thor", "~> 1.3"
  spec.add_dependency "prism", ">= 1.4", "< 3"
end
