# MonkeyControl

Make monkey patches an explicit, reviewed part of your Ruby application's
dependencies. MonkeyControl boots your application, compares the source of
methods and mixins with the source that owns their class, and reports
unapproved cross-source patches.

## Why

Gems and application code routinely reopen classes they do not own, such as
`String`, `Array`, or another gem's models. Those changes rarely show up in a
dependency diff, yet they change how your application behaves. MonkeyControl
records each patch you accept as a checked-in approval and fails CI when a
dependency upgrade or new code introduces one you have not reviewed.

## Installation

MonkeyControl **0.1.0** is unreleased; it is not yet published to RubyGems. Use
the GitHub source in your application's Gemfile:

```ruby
gem "monkey_control", git: "https://github.com/djezzzl/monkey_control", branch: "master"
```

Or use a local checkout:

```ruby
gem "monkey_control", path: "../monkey_control"
```

Then run `bundle install`.

## Quick start

From your application's root, initialize with an explicit trust choice, then
review and check:

```sh
bundle exec monkey_control init --preset current   # or none, ruby, rails
bundle exec monkey_control review
bundle exec monkey_control check
git add .monkey_control.yml .monkey_control/
```

- `none`: approve nothing; review every finding yourself.
- `current`: trust everything loaded now (not a curated safety judgment).
- `ruby`: approve findings matching the free curated Ruby-library baseline.
- `rails`: approve findings matching a curated Rails baseline from
  **MonkeyControl Pro (paid)**.

Run `bundle exec monkey_control check` in CI and after every dependency change.
Commands boot and run your application's code, so use them only in a trusted
project.

## Documentation

- [Getting started](https://github.com/djezzzl/monkey_control/blob/master/docs/getting-started.md): choosing a preset, the first review, checking dependency changes, and CI.
- [What is detected](https://github.com/djezzzl/monkey_control/blob/master/docs/detection.md): the patch types reported, global objects, removals, visibility, and source attribution.
- [Boot and trust](https://github.com/djezzzl/monkey_control/blob/master/docs/boot-and-trust.md): how Bundler and Rails applications are booted and why analysis never installs gems.
- [Configuration](https://github.com/djezzzl/monkey_control/blob/master/docs/configuration.md): `.monkey_control.yml` keys and the approval and todo files.
- [Checking and reviewing](https://github.com/djezzzl/monkey_control/blob/master/docs/checking-and-reviewing.md): `check` output, JSON, exit statuses, and `review` actions and filters.
- [Change tracking](https://github.com/djezzzl/monkey_control/blob/master/docs/change-tracking.md): opt-in fingerprints that report changed implementations of approved methods.
- [Unused decisions](https://github.com/djezzzl/monkey_control/blob/master/docs/stale-decisions.md): reporting and safely pruning unused approvals and todo debt.
- [Curated baselines](https://github.com/djezzzl/monkey_control/blob/master/docs/baselines.md): how baselines are selected, generated, and provided by Pro.
- [Known limits](https://github.com/djezzzl/monkey_control/blob/master/docs/known-limits.md): what a boot-time runtime scan cannot see.
- [Design rationale](https://github.com/djezzzl/monkey_control/blob/master/docs/design.md): why patches are judged by class ownership against a pristine Ruby process.

## MonkeyControl Pro

MonkeyControl Pro is a separate paid product that adds curation and team
workflow on top of this free core, such as curated Rails baselines, SARIF
output, and scanning after a test suite runs. The free core never depends on it.

## Compatibility

Ruby **>= 3.3**; CI covers Ruby **3.3, 3.4, and 4.0**. Rails applications are
supported for free through the `rails` bootstrap.

## Development

```sh
bundle install
bundle exec rake   # tests and Standard lint
```

`bin/console` provides an interactive development console. See
[AGENTS.md](https://github.com/djezzzl/monkey_control/blob/master/AGENTS.md) for contributor rules.

## Contributing

Report bugs or propose changes at
[djezzzl/monkey_control](https://github.com/djezzzl/monkey_control), following
[AGENTS.md](https://github.com/djezzzl/monkey_control/blob/master/AGENTS.md). Contributors and other community participants are
expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## License

Copyright Evgenii Demin. MonkeyControl's open-source core is available under
the [MIT License](LICENSE.txt).
