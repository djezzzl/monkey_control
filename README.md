# MonkeyControl

Make monkey patches an explicit, reviewed part of your Ruby application's
dependencies. MonkeyControl boots your application, compares the source of
methods and mixins with the source that owns their class, and reports
unapproved cross-source patches.

The MIT-licensed open-source core supports Ruby **>= 3.3** (CI: 3.3, 3.4, 4.0).
Source version **0.1.0** is unreleased; no RubyGems publication is claimed.

## Quick start

Add the gem from GitHub to your application's Gemfile and run `bundle install`:

```ruby
gem "monkey_control", git: "https://github.com/djezzzl/monkey_control", branch: "master"
```

Choose a preset explicitly, review findings, and commit your decisions:

```sh
bundle exec monkey_control init --preset current   # or none, core, rails (Pro)
bundle exec monkey_control check
bundle exec monkey_control review
git add .monkey_control.yml .monkey_control/
```

After adding or upgrading a dependency, run `check` again to surface new patches.

## Documentation

- [Getting started](docs/getting-started.md): installation, first run, and the day-to-day workflow after dependency changes.
- [Presets and curated baselines](docs/presets.md): what `none`, `current`, `core`, and Pro's `rails` approve during `init`.
- [What is detected](docs/detection.md): methods, mixins, global objects, removals, and visibility changes found in the loaded runtime.
- [Source attribution](docs/source-attribution.md): how findings are attributed to gems, the application, Ruby, or native code, and what identifies an approval.
- [Boot and trust](docs/boot-and-trust.md): how applications are booted and why commands must run only in trusted projects.
- [Configuration and stored decisions](docs/configuration.md): `.monkey_control.yml` options and the approval and todo files.
- [Tracking approved implementations](docs/change-tracking.md): opt-in fingerprints that report when an approved patch's implementation changes.
- [Checking and reviewing](docs/checking-and-reviewing.md): `check` output, exit statuses, and interactive or batch `review`.
- [Generating curated baselines](docs/baselines.md): the Rake task and workflow that produce the shipped core baselines.

## CI

After preparing your application's environment, run:

```sh
bundle install
bundle exec monkey_control check
```

Commit the config and decisions first. CI must provide any required environment
variables, secrets, database/services, and other boot prerequisites; the scanner
does not make an otherwise unbootable application work in an empty CI environment.

## Development

```sh
bundle install
bundle exec rake
```

The default Rake task runs the tests and Standard lint checks. `bin/console`
provides an interactive development console. Contributor and coding-agent
rules live in [AGENTS.md](AGENTS.md).

## Contributing

Report bugs or propose changes at
[djezzzl/monkey_control](https://github.com/djezzzl/monkey_control).
Contributors and other community participants are expected to follow the
[Code of Conduct](CODE_OF_CONDUCT.md).

## License

Copyright Evgenii Demin. MonkeyControl's open-source core is available under
the [MIT License](LICENSE.txt).
