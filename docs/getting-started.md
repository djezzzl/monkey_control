# Getting started

Configure MonkeyControl once, then run `check` whenever dependencies change.
Install it first as described in the [README](../README.md#installation).

## Choose an explicit preset

Initialize after installation, before adding the next dependency. Choose a preset
explicitly; `init` never decides what you trust for you:

```sh
bundle exec monkey_control init --preset current
```

| Preset | Initial approvals | When to choose it | Availability |
| --- | --- | --- | --- |
| `none` | Nothing; every finding needs review | Review the entire existing state yourself | Free |
| `current` | All currently observed patch identities, except existing todo debt | Explicitly trust your existing state and gate future additions | Free |
| `ruby` | Observed identities matching the bundled Ruby-library baseline | Start with free curated Ruby-library approvals and review the rest | Free; matching runtime baseline required |
| `rails` | Observed identities matching the curated Ruby and Rails baselines | Start with curated Rails approvals and review application-specific differences | Free; supported Ruby and Rails series required |

`current` is an explicit acceptance of what is loaded now, **not a curated safety
judgment**. Curated presets approve only the observed intersection with a
baseline; unused entries are never copied. On an unsupported Ruby or Rails
series, `--preset rails` exits with status 2, lists the supported combinations
and the alternatives, and never falls back. See [curated baselines](baselines.md).

## First run on Rails

On a supported Ruby and Rails series, start from the curated baseline and
review what remains, typically your own patches and gems beyond the default
`rails new` stack:

```sh
bundle exec monkey_control init --preset rails
bundle exec monkey_control review
```

## Reviewing from zero

Choose `current` if trusting your existing state is appropriate. For a
deliberate review from zero, use:

```sh
bundle exec monkey_control init --preset none
bundle exec monkey_control review --gem activesupport
# After inspecting a source's findings, explicitly approve that source:
bundle exec monkey_control review --gem activesupport --batch allow
bundle exec monkey_control review --gem application
```

When findings remain, `init` also lists how many need review per source (the
five largest, then a count of the rest) and suggests the next `check` and
`review --gem SOURCE` commands; it approves nothing beyond the chosen preset.

Batch approvals are your decision, not a substitute for curation.

`init` auto-detects the bootstrap: Rails projects (`config/environment.rb`) use
`rails`; others use `bundler`. Override it with `init --bootstrap rails|bundler`;
the choice is stored as `bootstrap` in `.monkey_control.yml`. See
[boot and trust](boot-and-trust.md).

For a non-Rails app, configure `require_paths` to load your actual application
entry point (see [configuration](configuration.md)). If it was not loaded
during initialization, load it before reviewing the remaining patches.

```sh
bundle exec monkey_control check
bundle exec monkey_control review
bundle exec monkey_control check
git add .monkey_control.yml .monkey_control/
git commit -m "Review initial monkey patches"
```

Check the config, per-source approvals, and any todo debt into Git.

## Check dependency changes

After adding or upgrading a dependency, run `check` again to surface **new
identities**. Do not rerun `init --preset current --force` as an upgrade
routine: it would approve newly observed patches without individual review.

For example, after the initial setup, add `gem "oj", require: false` to your
Gemfile and run `bundle install`. Merely installing a gem does not exercise its
patches. Load and activate the intended integration in your application's boot
path, for example:

```ruby
require "oj"
Oj.mimic_JSON
```

Then run `bundle exec monkey_control check`, inspect new reports, and explicitly
review the intended changes. A non-Rails app must load that boot file through
`require_paths`; Rails can load it from an initializer. The exact findings depend
on the integration and existing approvals: unchanged, already-approved
identities are not reported again by default. Enable
[`track_changes`](change-tracking.md) to also review implementation changes.

This Oj example demonstrates **partial detection**, not complete integration
coverage. `Oj.mimic_JSON` can produce findings for Ruby helpers, but its native
replacements of `JSON.parse`, `generate`, `dump`, `load`, and `pretty_generate`
go unreported. A clean check does not verify those replacements, even with
implementation tracking enabled. See the
[native provenance blind spot](known-limits.md#ruby-method-replaced-by-native-code-on-a-gem-owned-class).

## CI

After preparing your application's environment, run:

```sh
bundle install
bundle exec monkey_control check
```

Commit the config and decisions first. CI must provide any required environment
variables, secrets, database/services, and other boot prerequisites; the scanner
does not make an otherwise unbootable application work in an empty CI environment.
See [checking and reviewing](checking-and-reviewing.md) for output formats and
exit statuses.
