# Changelog

## [Unreleased]

- Record who applies runtime mixins and who wraps methods during boot, so a
  gem's own integrations are no longer reported: mixing a dependency's module
  into a class it owns (`extend T::Sig`), and Sorbet `sig` wrappers on methods
  it declared with `def`. A `sig`'d method a gem adds to a core class is now reported
  under that gem rather than `sorbet-runtime`, and a native core method copied
  with `alias_method` or `define_method` under the copying gem rather than
  `native-extension`. Without precise evidence, findings are attributed by
  location as before. Ruby behavior during boot is unchanged.

## [0.1.0] - 2026-12-16

- Add browser-only release preparation and explicitly approved RubyGems Trusted
  Publishing workflows, with isolated package checks and MFA-required metadata.
  No release is cut or published until the human requests it.
- List findings in a stable order: `check` (human and JSON), `review`, and
  `Evaluation::Result` sort them by class, type, name, source key and
  location instead of following Ruby's object iteration order, which varied
  between identical runs. Approvals that `init` adds are written in the same
  order.
- Parse each approval file once when loading `.monkey_control/allowed/`
  rather than twice, roughly halving approval loading time and allocations
  for `check`, `review` and `init` on large approval sets.
- Add a documented Ruby API, `MonkeyControl::Evaluation`, that runs `check`'s
  evaluation in-process: on the booted application, on a snapshot captured
  earlier with `Evaluation.capture_snapshot`, or only for findings added
  since an earlier snapshot, returning findings and `check`'s exit gate.
  `check`, `review` and `init` use it. Document the public API (also
  `Violation`, `Reporter`, the error classes and
  `Presets.register_baselines_dir`) and the pre-1.0 compatibility promise;
  everything else, including `Source`, `SourceAttribution` and `Provenance`,
  is internal.
- Classify directories and unreadable approval, todo, and config inputs as
  user errors (exit 2), with file-type and permission repair guidance, rather
  than unexpected failures. `check` remains read-only.
- Document partial detection of `Oj.mimic_JSON`: native replacements of Ruby
  methods on gem-owned classes, including JSON's parser/generator APIs, can go
  unreported. A clean check does not verify these native replacements.
- Clarify optional baseline lookups for legacy approval origins and add a
  maintainer release checklist; no release cut or publication is performed.
- Ship curated Rails baselines in the free gem: `init --preset rails` now
  works without MonkeyControl Pro for Ruby 3.3, 3.4 and 4.0 with Rails 7.2,
  8.0 and 8.1, observed in each Rails version's default `rails new` app and
  including the matching Ruby baseline. Other Ruby or Rails series fail with
  the supported combinations and free alternatives, never a fallback. Rails
  baselines are generated and checked for freshness (and for a clean first run
  on a fresh app) by the same Generate baselines workflow, with each
  generating app's Gemfile and lock recorded in `provenance/`.
- Boot Rails applications with `config.eager_load` forced on, so `init` and
  `check` observe the same runtime with or without `CI`, including framework
  code and routes.
- Do not report Rails' wiring of helpers from the controllers' `helpers_path`
  (such as `ApplicationHelper`) into their generated helper modules; the same
  helper mixed in elsewhere is still reported.
- Exit with status 2 and a repairable message, instead of an unexpected error,
  for a `.monkey_control.yml` that is not a mapping, has a non-mapping `watch`,
  non-string path lists, or YAML that needs Ruby objects; and for stored
  approval, todo, or baseline `source_location` values that are not null or
  `[path, line]`. Accept `--verbose` on every command, `--version`, and
  `<command> --help`; the missing-config error lists the `init --preset`
  choices. `init` lists remaining findings per source with next-step commands.
  The packaged gem no longer includes README.md (docs/ was already excluded);
  documentation is linked through `documentation_uri`.
- Rename `init --preset core` and the corresponding approval origin to `ruby`
  without an alias or schema version change. Use `STOCK_LIBRARIES=true` to
  generate the Ruby baseline with reviewed stock libraries.
- Warn about unused explicit approvals and todo entries in `check`, with an
  opt-in `strict_stale` gate and scoped `review --prune` / `init --prune`;
  preserve read-only checks, version-1 decisions, and unchanged decision files.
  Track copied preset origins and silently clean up unused library-managed
  approvals during init/review, never reporting them as stale. Reject invalid
  stored patch types/origins with exit status 2. Approval files are scoped to
  the recorded Ruby/Rails major.minor release, so patch upgrades keep warning.
- Expand Ruby baselines to reviewed, per-Ruby stock standard-library requires,
  including `tmpdir`/`etc`'s `IO#pathconf`. Keep unrelated application patches
  unapproved and copy only observed preset identities during init. Cover
  load-order-dependent `OpenStruct` aliases by loading `ostruct` last.
- Reuse the manual Generate baselines workflow in PR/master CI and fail with a
  diff and regeneration instructions when shipped Ruby baselines are stale;
  pin Ruby patches and generation dependencies for reproducible freshness.
- Shorten README to an overview with one-sentence links, moving feature detail
  to `docs/` (getting started, detection, boot and trust, configuration,
  checking and reviewing, change tracking, curated baselines). Add a known
  limits page, a configuration key reference, and the optional JSON `status`,
  `implementation`, and `previous_implementation` fields.
- Replace the obsolete v1 planning notes in `docs/superpowers/` with a short
  design rationale page (`docs/design.md`).
- Add `AGENTS.md` contributor and coding-agent rules (development, free/Pro
  boundary, documentation, and pull request review cycle).
- Add opt-in YAML `track_changes` for per-approval normalized Prism source
  fingerprints and attributable native-gem-version proxies. Report changed
  implementations separately from patch types, warning by default with an
  independent `strict_changes` gate. Keep checks read-only, legacy approvals
  valid, and schema v1 compatible; support explicit review fingerprint refresh,
  metadata replacement on reapproval, and effective deferral of changed approvals.
  Surface unavailable coverage without inventing fingerprints.
- Require Ruby >= 3.3 and run the test/style CI matrix on Ruby 3.3, 3.4, and 4.0.
  Drop end-of-life Ruby 3.2 before release: its untraceable `(eval)` locations
  for JSON and Psych methods prevent strict baseline generation.
- Detect cross-source methods and mixins in loaded Ruby applications using
  class ownership, source attribution, and a pristine Ruby subprocess snapshot.
  Cover named singleton mixins and shadowed anonymous-module methods; ignore
  application-owned classes while reporting application patches to other classes.
- Detect methods and mixins added to Ruby's global objects (`main`, `ENV`,
  `ARGF`, `ARGV`, `STDIN`, `STDOUT`, `STDERR`), reported under those labels,
  e.g. `ENV.feature_flag`. Scan before restoring the boot-time output redirect,
  which would otherwise discard methods the boot defined on `STDOUT`.
- Report plain-Ruby methods removed or undefined after boot, including
  inherited methods a plain-Ruby class had and newly undefines, as
  `removed_instance_method`/`removed_singleton_method` identities attributed to
  `unknown`, since removals leave no source location.
- Detect final visibility changes to pristine Ruby's instance/singleton
  methods, own or inherited, as destination-specific, unknown-source
  identities, without double-reporting added/redefined method patches. Support
  approvals, todo, initialization, review, and human/JSON reports; document
  attribution and scope limitations.
- Attribute code to gems, the application, Ruby core/stdlib, native extensions,
  or unknown sources, including applications nested in gem checkouts and
  dependencies vendored inside applications.
- Cache source attribution per path and precompute root matching for faster
  initialization, checks, and reviews in large bundles.
- Index attribution roots by path so lookup walks a file's parent directories
  instead of scanning every gem root, without changing attribution results.
- Index approval identities per source for constant-time average lookups without
  changing approval-file order or source-location handling.
- Index todo identities for constant-time average lookups, additions, and
  removals without changing todo-file order or serialization.
- Boot Bundler or Rails applications (with Rails eager loading), activating the
  target bundle before inherited Ruby preloads and preserving Ruby options.
- Require an explicit `init --preset none|current|ruby|rails`, including with
  `--force`: `none` approves nothing, `current` explicitly trusts the observed
  state, `ruby` uses the bundled Ruby-library baseline, and `rails` the bundled
  Ruby and Rails baselines. Missing selections exit 2 before boot/writes.
- Ship Ruby baselines, generated on Ruby 3.3.14, 3.4.13, and 4.0.10, so
  `init --preset ruby` works on every supported Ruby. Add baseline-directory
  registration for provider gems, with explicit errors (no fallback) for
  unavailable baselines.
- Keep existing projects unaffected: `check` and `review` use persisted approvals
  and todo debt, not the init preset or its baseline.
- Review identities interactively or with explicitly scoped batch actions;
  persist approvals and todo debt, display source locations, and save progress
  on quit or EOF. Promote approved todo entries out of debt.
- Check with human/JSON reports, strict-mode gating, optional strict todo debt,
  source exclusions, and distinct violation/user-error/unexpected exit statuses.
- Preserve config and todo during forced initialization; refuse unrecognized
  approval-store contents before writing and avoid writes on init boot/preset
  failures.
- Reject approval, todo, and baseline files with unsupported versions, missing
  or non-array `entries`, or malformed entries in every command (exit 2), so
  `check` never honors decisions from a schema it does not understand.
- Leave unchanged approval files untouched on init/review, preserving `generated_at`
  until entries or runtime metadata change.
- Provide an installed baseline-generation Rake task and manual GitHub workflow
  with artifacts and optional baseline commits, without release or merge actions.
- Document source installation, initial trust choices, dependency-change checks,
  runtime/native-code limitations, and application boot requirements for CI.
