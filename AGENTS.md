# Agent and contributor rules

Rules for anyone, human or coding agent, changing **MonkeyControl**, the
MIT-licensed open-source core. Follow them on every change and every pull
request.

## Project facts

- Author and copyright holder: **Evgenii Demin** <lawliet.djez@gmail.com>.
- License: **MIT** ([LICENSE.txt](LICENSE.txt)). Everything in this repository
  is open source.
- Supported Ruby: **>= 3.3** (`required_ruby_version` in the gemspec). CI runs
  Ruby **3.3, 3.4, and 4.0** ([.github/workflows/main.yml](.github/workflows/main.yml)).
- Runtime dependencies: `thor` (CLI) and `prism` (implementation
  fingerprints). Do not add a runtime dependency without a strong reason.
- The default branch is `master`.

## Free core vs. MonkeyControl Pro

This repository is the free core. **MonkeyControl Pro** is a separate, private,
proprietary product.

- Free: detection, scanning, source attribution, approvals and todo debt,
  `check`/`review`/`init`, Rails and Bundler boot, curated **Ruby** (Ruby
  plus reviewed stock standard-library requires) and **Rails** (default
  `rails new` app) baselines, and the baseline generators.
- Pro: further curation, interpretation, and team workflow, such as SARIF
  output, post-suite scanning, source diffs, curated verdicts, and popular-gem
  baselines.
- Never add Pro features, proprietary code, or Pro implementation details
  here. Free features must not silently depend on Pro; for example, an
  unsupported Ruby/Rails series fails `--preset rails` with free guidance and
  no fallback. `Presets.register_baselines_dir` stays a generic extension
  point.

## Development

```sh
bundle install
bundle exec rake               # tests + Standard lint (the CI command)
bundle exec rake test          # tests only
bundle exec rake standard      # lint only
bundle exec rake standard:fix  # autofix lint
```

- Run `bundle exec rake` before pushing; it must pass. Run it on the oldest
  supported Ruby (3.3) too when touching version-sensitive reflection or Prism
  code.
- After detection, provenance, scanning, bootstrap, generator, stock-library
  list, or supported Ruby/Rails/dependency changes, run **Generate baselines** on
  your branch with `commit_baselines: true` and review its commit. PR/master CI
  reuse this workflow and fail with a diff when any shipped Ruby or Rails
  baseline is stale.
  Do not maintain a separate regeneration recipe; see [docs/baselines.md](docs/baselines.md).
- CI and baseline generation pin exact Ruby patches and generation tool versions.
  Update those pins deliberately with the reviewed stock profiles and baselines,
  rather than letting unrelated upstream releases change freshness inputs.
- Code style is [Standard](https://github.com/standardrb/standard), targeting
  Ruby 3.3 ([.standard.yml](.standard.yml)). Every Ruby file starts with
  `# frozen_string_literal: true`.
- Tests use Minitest in `test/monkey_control/*_test.rb`, with fixture
  applications in `test/fixtures/` (`dummy_plain_gem`, `dummy_rails_app`).
  End-to-end CLI behavior belongs in `cli_integration_test.rb`.

### Architecture

The code lives in `lib/monkey_control/`:

- `cli.rb`, `cli/*`: Thor commands (`init`, `check`, `review`) and the shared
  scan pipeline. Keep them thin: parse options, call domain objects, report.
- `bootstrap/*`, `bundle_setup.rb`, `boot_output.rb`: boot the target
  application (Bundler or Rails) without installing anything.
- `scanner.rb`, `snapshot.rb`, `pristine_ruby.rb`: capture the loaded runtime
  and the pristine Ruby subprocess to compare against.
- `source.rb`, `source_attribution.rb`, `provenance.rb`, `policy.rb`: decide
  who wrote each method or mixin and what counts as a cross-source patch.
- `violation.rb`, `allowlist.rb`, `todolist.rb`, `schema.rb`, `config.rb`:
  identities, stored decisions, and their strictly validated file formats.
- `implementation.rb`: opt-in normalized Prism fingerprints.
- `presets.rb`, `baselines/`, `baseline_generator*`: presets and curated
  Ruby and Rails baselines. Rails baselines come from
  `script/generate_rails_baseline.rb` (not packaged), with each generating
  app's Gemfile and lock recorded in `provenance/`.
- `reporter.rb`: human and JSON output.

### Code rules

- Write readable code with clear, well-named abstractions; put new behavior in
  the object that owns that responsibility rather than growing the CLI.
- Keep changes focused on one concern. Do not refactor unrelated code in the
  same pull request.
- Comment only what needs clarification, especially *why* a reflection or
  Ruby-version workaround exists.
- Never guess: report unavailable or `unknown` rather than inventing
  attribution, fingerprints, or fallbacks. Reject malformed stored decisions
  with exit status 2 rather than silently trusting them.
- Analysis commands must not install gems or write files they are not meant to
  write (`check` never writes).

### Tests

- Add focused tests for every new behavior or bug fix; they must fail without
  the change.
- Do not write tests that only restate the implementation, constants, or
  framework behavior.

### Changelog and docs

- Add a user-facing entry under `## [Unreleased]` in
  [CHANGELOG.md](CHANGELOG.md) for every behavior change.
- Update the matching `docs/<name>.md` in the same pull request.
- Do not bump the version, tag, or publish releases unless the human asks.
- Release tooling is not release authorization: agents must not dispatch
  **Prepare release** or **Release** (even dry runs), bump the source version,
  date a release, create tags, or publish without a separate explicit human
  request for that release. Follow [docs/releasing.md](docs/releasing.md);
  never approve deployments or merge release PRs on the human's behalf.

## Documentation rules

- [README.md](README.md) stays short and readable and follows README best
  practices: what the project is, a quick start, links to documentation,
  development, contributing, and license.
- Each feature's detailed description lives in its own `docs/<name>.md`.
  README links to it with a **one-sentence summary**, e.g.
  `- [Curated baselines](docs/baselines.md): generating and maintaining curated Ruby baselines.`
- When adding a feature, create or extend its `docs/<name>.md` and add or update
  its README link. Do not add long explanations to README.
- Some existing README sections predate this rule; they are moved to `docs/`
  in dedicated pull requests. Do not move them as a side effect of unrelated
  work.
- Use relative links between README and docs. `README.md` and `docs/` are
  excluded from the packaged gem.
- Do not commit planning or working notes (agent plans, specs, scratch files).
  Record decisions in pull request descriptions and lasting documentation in
  `docs/`.

## Pull requests and the review cycle

Use the `gh` CLI for pull requests, review requests, and thread replies.

1. Open the pull request with `gh pr create` from a focused branch. Describe
   what changed and why. Do not add Agent assessment blocks.
2. Request **both** reviews:
   - **GitHub Copilot review**, e.g.
     `gh pr edit <number> --add-reviewer @copilot` (or request it in the UI).
   - **Exactly one independent subagent code review** on a strong model such as
     Claude Opus 5.5 or Gemini 4 Neon. The orchestrating agent chooses the
     reasoning effort. Give the reviewer the full diff and context.
3. **Wait until feedback from both reviewers is available** before acting on
   either.
4. For each finding:
   - **Valid**: fix it, push, and reply in the thread with what changed.
   - **Invalid**: reply with evidence (code, tests, docs) explaining why, and
     resolve it.
   - **Not worth fixing**: a very rare or narrow edge case whose fix costs more
     than it gains. Reply briefly with the reason and resolve it; if users could
     hit it, also record it in [known limits](docs/known-limits.md).
   - **Detection code**: a finding is worth fixing only if it could hide a real
     patch (a false negative) or change application behavior during the scan.
     Decline anything else, such as an exotic case that only adds an extra
     report, the same way. This does not relax the code rules above (for
     example, `check` never writes and attribution is never guessed).
   - **In doubt** about a finding or a product decision: **ask the human for a
     decision**. Do not guess.
5. After material changes, re-request both reviews and repeat from step 3.
6. The cycle is done when no reasonable findings remain, every review thread is
   resolved (declined ones answered with a short reason), and CI is green on
   the final head commit. It does not require a reviewer to leave zero
   comments.
7. **Never merge.** The human merges.
