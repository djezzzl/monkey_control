# Releasing

Only the human maintainer authorizes and performs a release. Preparing a pull
request is not permission to bump versions, create tags, or publish a gem.

- [ ] Confirm the release commit is reviewed and its final-head CI is green,
  including the supported Ruby matrix and Ruby/Rails baseline freshness checks.
  Run `bundle exec rake` on that commit before publishing.
- [ ] Prepare release notes from `CHANGELOG.md`, including known detection
  limits. At the authorized first release cut, move the release entries into
  a dated `## [0.1.0] - YYYY-MM-DD` section and keep an `[Unreleased]` section for
  future changes; remove the statement that no release has been published.
- [ ] At that cut, switch README's primary installation instructions to
  RubyGems (`gem "monkey_control"` and `bundle install`), removing the unreleased
  notice. Keep GitHub/path installation optional. Do not make these changes
  merely while preparing the checklist.
- [ ] Confirm the source version, intended tag (`v0.1.0` for the first release),
  changelog version, and built gem version agree. Check that the tag/version
  is not already published and the release worktree is clean.
- [ ] Run `bundle exec rake build` and inspect the gem manifest: executable,
  license, runtime/task code, signatures, changelog, and all shipped Ruby/Rails
  baselines must be present; tests, fixtures, workflows, provenance, scripts,
  README, docs, and working notes must be absent.
- [ ] Install the built gem into a clean, isolated gem environment. Check
  `monkey_control --version`, command help, and a minimal Bundler application's
  `init --preset current` followed by `check`. Use only the packaged gem, not a
  path dependency, and supply the application's boot prerequisites.
- [ ] Verify RubyGems credentials, the intended account and gem ownership,
  publishing permissions, and MFA readiness without committing or printing
  secrets. Review what the release task will tag, push, and publish.
- [ ] The **human** runs `bundle exec rake release` from the approved clean
  release commit. This task creates/pushes the tag and publishes the gem; agents
  must not run it. Publish the corresponding GitHub release notes.
- [ ] Verify the RubyGems version and metadata, tag target, GitHub release notes,
  and installation instructions. Install the published version into another
  clean environment and repeat the version/help and init/check smoke test.
