# MonkeyControl — v1 Design

> Historical design: preset/distribution details below are superseded by the
> [current README](../../../README.md#configure-once-then-check-changes).
> Init now requires explicit `none|current|core|rails`; only core baselines ship
> free, Rails curation belongs to paid MonkeyControl Pro, and there is no fallback.

**Date:** 2026-05-24
**Status:** Approved (brainstorming phase)
**Project:** `monkey_control` Ruby gem

## Goal

Detect and control unwanted monkey patches in Ruby projects. Gems that ship in a typical bundle can silently re-open core classes (`String`, `Array`, `Hash`), patch framework internals (`ActiveRecord::Base`, `ActionController`), or modify other gems (`Devise` extending `Warden`). These changes are routinely undocumented and surface as hard-to-debug behavior, performance regressions, or security issues.

`monkey_control` makes those patches *visible*, *attributable*, and *reviewable*: every change to a watched class is enumerated, attributed to a specific gem and source location, and gated by an explicit checked-in allowlist. The team approves what they've chosen to live with; everything else is a CI failure.

## Primary use case (v1)

**Boot-time / CI drift detector**, invoked via CLI. The check loads the application, scans loaded state, compares against the allowlist, and fails when an un-approved patch is present.

Other activation modes (install-time guard, runtime monitor, production safety net) are noted as future work and explicitly out of scope.

## Scope of watched code

Every class and module, including the application's own changes to classes it does not own (e.g. the app adding `Array#sum_squares`). Code only counts as a patch when it lands in a class owned by a *different* source (see "Source attribution"); the application's own classes are never watched. The user starts from a *preset* baseline (`core`, `rails`, or `current`) and reviews the delta between that baseline and the loaded reality.

## File layout

Three files form the configuration and state.

### `.monkey_control.yml` — user-edited config

Small, hand-edited. Holds setup, not data.

```yaml
preset: rails          # core | rails | current
bootstrap: rails       # rails | bundler (auto-detected by `init`)
require_paths: []      # additional requires for non-Rails apps
watch:
  exclude_gems: []     # gems whose internal patches we ignore
strict: true           # raise on violation vs. warn
strict_todo: false     # whether todo entries also fail the build
```

### `.monkey_control/allowed/<gem>.yml` — machine-maintained allowlist, split by source gem

Each file lists deviations attributed to one gem. Bounded size per file. PRs reviewing a gem upgrade touch exactly one file.

```yaml
version: 1
ruby: "3.3.0"
rails: "7.1.2"
generated_at: "2026-05-24T12:00:00Z"
entries:
  - class: "String"
    type: instance_method
    name: blank?
    source_location: "activesupport-7.1.2/lib/active_support/core_ext/object/blank.rb:24"
  - class: "ActiveRecord::Base"
    type: ancestor
    name: "Devise::Models"
    source_location: "devise-4.9.0/lib/devise/models.rb:1"
  - class: "Date"
    type: singleton_method
    name: parse_with_extras
    source_location: "activesupport-7.1.2/lib/.../calculations.rb:80"
```

Four entry types: `instance_method`, `singleton_method`, `ancestor` (module included or prepended) and `singleton_ancestor` (module extended). Approving one side does not approve the other.

**Key invariant:** the allowed file lists only *deviations* from the natural state of a class. Anything plain Ruby already has, and methods/mixins written by the class's own source, are **not** enumerated.

### `.monkey_control/todo.yml` — temporarily-allowed violations (debt ledger)

Same schema as `allowed/<gem>.yml`, plus an `added_at` timestamp per entry. Single file (intended to be small and shrinking). `check` reports todo entries as warnings; `strict_todo: true` promotes them to failures.

### `baselines/` — shipped with the gem

Pre-generated YAML baselines for common Ruby/Rails version combinations, produced by a GitHub Actions matrix workflow on a minimal environment.

```
lib/monkey_control/baselines/
  ruby-3.2.yml
  ruby-3.3.yml
  ruby-3.4.yml
  ruby-3.3-rails-7.1.yml
  ruby-3.3-rails-8.0.yml
  ...
```

Each file has the same shape as `allowed/<gem>.yml` (split per gem) but lives inside the gem package. `init --preset=rails` looks up the closest match for the user's Ruby+Rails versions and copies it.

**v1 minimum shipped set:** the gem ships from day one with baselines for the *latest stable* Ruby (3.4) and the *latest stable* Rails (8.0) on that Ruby. The GitHub Actions matrix expands the matrix over time as separate PRs against this gem. `--preset=current` works without any shipped baseline and is always the fallback when no match is found.

## Components

Four internal units. Each has one purpose; each can be tested in isolation.

### `Bootstrap`

Loads the user's app into the current Ruby process so all gem-applied patches materialize in memory.

Two strategies:
- **`RailsBootstrap`** — `require "config/environment"` with `RAILS_ENV=test`.
- **`BundlerBootstrap`** — `Bundler.require` plus user-listed `require_paths`.

Auto-detected by `init`; overridable in config. Failure raises `Bootstrap::Error`.

### `Scanner`

Walks `ObjectSpace.each_object(Module)` once and produces a `Snapshot` value object. For each named class/module:

- `ancestors` / `singleton_ancestors` — names of modules included or prepended / extended into this very class/module (not those inherited from a superclass, nor those brought in by another named mixin)
- `anonymous_mixin_methods` — `[name, source_location]` pairs for every method of nameless modules mixed in, per side
- `instance_methods` — `{name => source_location}` for every instance method
- `singleton_methods` — `{name => source_location}` for every singleton method

Source locations come from `Class.instance_method(name).source_location` (and analogous for singletons). `nil` source_locations are kept as `nil`. Anonymous modules (no name, or nested in an anonymous module: `#<Class:0x…>::Foo`) are skipped.

The scanner does no interpretation: it does not filter "patches" from "non-patches." That's `Policy`'s job.

### `Policy`

Pure function: `(snapshot, allowlist, todo) → [Violation]`.

For each class in the snapshot, for each method/ancestor:

1. Ignore if plain Ruby already has it with the same location (see "Pristine Ruby" below).
2. Ignore if it comes from the same source as the class owner (see "Source attribution" / "Class ownership").
3. Look it up in `allowed/<source_gem>.yml`. Hit → allowed.
4. Look it up in `todo.yml`. Hit → warning (or violation if `strict_todo: true`).
5. Miss → **violation**.

The preset baseline is **not** an input here — it's consumed only by `init` to seed `allowed/<gem>.yml` files. After init, the allowed files are authoritative for every subsequent `check` and `review`.

Pure function: trivially testable with hand-built inputs.

### `CLI`

Three subcommands (`init`, `check`, `review`) plus formatting and IO. Wires `Bootstrap → Scanner → Policy` and presents results. Takes argv, returns an exit code. Uses no global state.

## Detection engine: data flow

The check pipeline is linear: **Bootstrap → Scanner → Policy → Reporter**.

### Source attribution

Every piece of code is attributed to a `Source`, one of:

| Source | Key (allowlist file / report) | How it is recognized |
|---|---|---|
| Ruby core | `ruby-core` | Exists in the pristine Ruby snapshot with the same location; `<internal:…>` paths |
| Ruby stdlib | `ruby-stdlib` | Path under `RbConfig` `rubylibdir` / `rubyarchdir` |
| Gem | the gem name | Path under a Bundler spec's `full_gem_path`, or a RubyGems `…/gems/<name>-<version>/` directory |
| Application | `application` | Path inside the project root |
| Native extension | `native-extension` | A native method (`source_location == nil`) that plain Ruby does not have on a core class, e.g. `oj` adding `Array#to_json` |
| Unknown | `unknown` | `(eval)`, `(irb)`, any path outside the above. Never matches anything, so always reported. `(eval at <file>:<line>)` (Ruby 3.3+) is attributed to `<file>` |

Paths are matched longest-root-first, so a gem vendored inside the app (`vendor/bundle`) belongs to the gem. A default gem installed as a regular gem (newer `json`) resolves to its gem name; the copy shipped in `rubylibdir` resolves to `ruby-stdlib`.

### Pristine Ruby

`PristineRuby.capture` runs the scanner in a fresh `ruby` subprocess with Bundler's environment removed. Whatever it finds — classes, methods with their locations, mixins — is Ruby's natural state: such methods are attributed to the class's owner, even when they live in a Ruby file (e.g. RubyGems' `Kernel#require`).

### Class ownership

- A class plain Ruby already defines is owned by the dominant source of its plain-Ruby methods, counting native and `<internal:…>` methods as `ruby-core`. So `Array` and `Kernel` are owned by `ruby-core`, while `Gem` (created from C, but written in `rubygems.rb`) is owned by `ruby-stdlib`, and RubyGems' lazily loaded files are not patches of it.
- Otherwise its owner is the source of the file that first defined its constant (`Object.const_source_location`).
- Constants created in C report no file: fall back to the owner of the enclosing namespace (`JSON::Ext::Generator` → `JSON`), then to the dominant source of its methods, then to `native-extension`.

### The rule

A method or mixin is a patch iff its source differs from the class owner. Consequences:

- A gem spreading a class over many files is not a patch; neither is the app reopening its own classes.
- The application adding `Array#sum_squares` **is** a patch (source `application`), allowlisted in `allowed/application.yml` like any gem.
- Native methods on a non-core class are attributed to the owner (native code can't say which library compiled it); on a core class they are reported as `native-extension`.
- Only modules mixed into the class itself (included, prepended or extended) are checked; those arriving via a superclass are checked on that superclass. Mixing in Ruby's own modules (`Comparable`) is not a patch, and an application-owned class may mix in anything.
- Anonymous modules (`String.include(Module.new { ... })`) can't be allowlisted by name, so their methods are judged one by one, attributed by `source_location` and reported as instance/singleton methods of the class they were mixed into. Application-owned classes are exempt entirely, including methods gems generate on them (`has_many`, `enum`) and anonymous modules Rails mixes into models.

### Baselines

Stdlib and native-extension patches of core classes (e.g. `json` mixing generator modules into `Array`) now surface. Baselines cover them the same way as gem patches: they ship `allowed/ruby-stdlib.yml` / `allowed/<gem>.yml` entries that `init` seeds.

### Edge cases (handled, not silently dropped)

| Case | Handling |
|---|---|
| Anonymous class/module | Skipped; counted in `--verbose` summary. |
| `source_location == nil` on a core class, not in plain Ruby | source = `native-extension`; user must allow explicitly. |
| `source_location == nil` on any other class | Attributed to the class owner. |
| `eval`'d code (path = `(eval)` or similar) | source = `unknown`; always reported. `(eval at <file>:<line>)` is attributed to `<file>`. |
| Several native extensions adding the same method | Indistinguishable: all share the `native-extension` key (known limitation). |
| Vendored gems (`vendor/gems/foo`) | Resolved via Bundler spec paths transparently. |
| Refinements | Out of scope for v1; documented as a known limitation. |
| Anonymous module via `Module.new` in ancestor chain | Can't be allowlisted by name; its methods are judged one by one (see "The rule"). |
| Orphan `allowed/<gem>.yml` (gem removed from Gemfile) | `check` warns; v1 does not auto-prune. |
| Baseline gem version doesn't exactly match lockfile | `init` falls back to nearest minor with a warning. |
| Same method patched by multiple gems via prepend | Only topmost `source_location` is captured by `Method#source_location`. Documented limitation. |

## CLI commands

### `monkey_control init`

Auto-detects environment, picks a sensible default, writes the three files.

**Flags:**
- `--preset=core|rails|current` — required choice unless auto-detected. `core` = Ruby/stdlib only baseline. `rails` = closest bundled Ruby+Rails baseline. `current` = snapshot whatever is loaded now.
- `--bootstrap=rails|bundler` — overrides auto-detection.
- `--force` — overwrite existing files.

**Flow:**
1. Detect: Rails app? Read `Gemfile.lock` for Ruby + Rails version.
2. With `--preset=rails`, pick baseline matching versions; warn and fall back to nearest minor if no exact match.
3. Run Bootstrap → Scanner to capture current state.
4. Compare current against preset; intersection is written to `allowed/<gem>.yml` files. Patches in current but not in the preset are left for `review`.
5. Write `.monkey_control.yml`.
6. Print summary: config written + N allowed files (M entries) + K patches need review.

With `--preset=current`, step 4 simplifies: every observed patch is written to `allowed/`. No follow-up review forced.

### `monkey_control check`

The CI command. Exit code 0 on success, 1 on violations.

**Flags:**
- `--format=human|json`
- `--strict` / `--no-strict` (override config)

**Flow:**
1. Bootstrap → Scanner → Policy.
2. Print violations grouped by `source_gem`. Each shows: class, method/ancestor, source_location.
3. Exit 0 if no violations OR violations all in `todo.yml` AND config is `strict: false`. Otherwise exit 1.
4. `--format=json` emits structured output for CI consumption.

Todo entries appear as informational warnings unless `strict_todo: true`.

### `monkey_control review`

Interactive walk through violations.

**Per-violation prompt:**

```
ActiveRecord::Base  (instance_method)
  #paranoid?
  Defined by: paranoia (paranoia-2.6.3/lib/paranoia.rb:50)

  [a]llow   — move to allowed/paranoia.yml
  [t]odo    — move to todo.yml (with timestamp)
  [s]kip    — leave as violation for now
  [q]uit    — save progress and exit
  [?]       — help
>
```

**Flags:**
- `--gem=<name>` — only review violations from this gem.
- `--class=<name>` — only review violations on this class.
- `--batch=allow|todo` — non-interactive bulk action. Refuses to run without an explicit filter to prevent foot-shooting.

**Flow:**
1. Same as `check` to get violation list.
2. Loop, prompt per violation, mutate the appropriate yml file in place (atomic write).
3. On `[q]uit` or end of list: print summary, exit 0.

## Workflows

### Day-one adoption

```
$ bundle add monkey_control --group=development,test
$ bundle exec monkey_control init --preset=rails
   ... detected Ruby 3.3.0, Rails 7.1.2
   ... using baseline ruby-3.3-rails-7.1.yml
   ... wrote .monkey_control.yml and .monkey_control/allowed/ (143 entries from 12 gems)
   ... 38 patches need review — run `monkey_control review`
$ bundle exec monkey_control review
   ... walks the 38
$ git add .monkey_control* && git commit
```

### Ongoing — gem bump

```
$ bundle update devise
$ bundle exec monkey_control check
   ✗ 4 new violations in devise (4.9 → 4.10)
$ bundle exec monkey_control review --gem=devise
   ... walks 4
$ git add .monkey_control/allowed/devise.yml && git commit
```

## Error handling

| Error | Cause | Exit |
|---|---|---|
| `Bootstrap::Error` | App failed to load (syntax, missing gem, Rails config). | 2 |
| `Config::Error` | `.monkey_control.yml` missing or malformed. Points to `init`. | 2 |
| `Baseline::NotFoundError` | No usable baseline for user's Ruby/Rails versions. Lists available; suggests `--preset=current`. | 2 |
| Violations found | Normal `check` failure. | 1 |
| Success | No violations (or all in todo with non-strict). | 0 |
| Unexpected error | Anything else. Prints class + message + `--verbose` hint. | 3 |

`Policy` never raises on violations — they are return values. Only structural problems (corrupted yml) raise.

## Testing strategy

- **`Scanner`** — fixtures: `Module.new { ... }`, `prepend`, define methods at test time; assert snapshot shape. No I/O, no app boot.
- **`Policy`** — pure function tests: hand-built `Snapshot` + hand-built allowlist + preset → assert `[Violation]`. Covers every entry type and every attribution outcome.
- **`Bootstrap`** — integration: `test/fixtures/dummy_rails_app/` and `test/fixtures/dummy_plain_gem/`. Assert Bootstrap returns without raising and loads expected constants.
- **`CLI`** — end-to-end via `Open3.capture3` against `exe/monkey_control`. Assert on stdout/stderr/exit code and file contents. Uses `Tempfile` directories.
- **Baselines** — a separate test job validates that each shipped baseline file parses and matches the schema. Baseline *generation* is a Rake task driven by GitHub Actions on a matrix of Ruby × Rails versions.

## Out of scope for v1 (catalogued)

- Runtime / production monitoring of patches applied after boot.
- Method-body fingerprinting (catching internal changes within a method body across versions).
- `bundle install` / `bundle update` hooks.
- Refinement-aware detection.
- Programmatic API surface — gem is CLI-only in v1; library use is undocumented.
- Auto-pruning of orphan `allowed/<gem>.yml` files when a gem is removed from the Gemfile.

## Architecture principles

- **Single-purpose units.** `Bootstrap`, `Scanner`, `Policy`, `CLI` each do one thing and know nothing about the others' internals.
- **Pure where possible.** `Policy` is a pure function. `Scanner` reads global state but produces a pure value. Side effects are isolated to `Bootstrap` and `CLI`.
- **No reference subprocess.** Detection is in-process via `source_location` heuristics. Per-version Ruby/Rails state is captured offline by CI into shipped baseline files.
- **Allowlist records deviations only.** Files do not enumerate every method in the universe — only what departs from the natural state of each class.
- **Split allowlist by source_gem.** Diffs are gem-centric; PRs touching a gem upgrade modify exactly one file.
