# Getting started

## Supported Ruby

The MIT-licensed open-source core supports Ruby **>= 3.3**, with CI covering
Ruby **3.3, 3.4, and 4.0**. The current source
version is **0.1.0**, unreleased; no RubyGems publication is claimed.

Ruby 3.2 is end-of-life and reports untraceable `(eval)` source locations for
some JSON and Psych methods. Ruby 3.3+ supplies eval caller locations, allowing
baseline generation to retain strict source attribution without forcing
dependency upgrades in applications.

## Install from source

Until a release is published, use the public GitHub source in your application's
Gemfile, not `gem install monkey_control` from RubyGems:

```ruby
gem "monkey_control", git: "https://github.com/djezzzl/monkey_control", branch: "master"
```

Or use a local checkout:

```ruby
gem "monkey_control", path: "../monkey_control"
```

Run `bundle install`. The examples below run from the application's root.

## Configure once, then check changes

Initialize after installation, before adding the next dependency. Choose a preset
explicitly; `init` never decides what you trust for you:

```sh
bundle exec monkey_control init --preset current
```


See [presets and curated baselines](presets.md) for what each preset approves
and which are free.

**Recommended free first run, including Rails:** choose `current` if trusting
your existing state is appropriate. For a deliberate review from zero, use:

```sh
bundle exec monkey_control init --preset none
bundle exec monkey_control review --gem activesupport
# After inspecting a source's findings, explicitly approve that source:
bundle exec monkey_control review --gem activesupport --batch allow
bundle exec monkey_control review --gem application
```

Batch approvals are your decision, not a substitute for Pro curation. `core` is
also free for Rails users, but curates only Ruby's own libraries, not Rails.
Bootstrap is still auto-detected: Rails projects (`config/environment.rb`) use
`rails`; others use `bundler`. Override with `--bootstrap rails|bundler`.

For a non-Rails app, configure `require_paths` to load your actual application
entry point (see [configuration](configuration.md)). If it was not loaded during initialization, load it
before reviewing the remaining patches.

```sh
bundle exec monkey_control check
bundle exec monkey_control review
bundle exec monkey_control check
git add .monkey_control.yml .monkey_control/
git commit -m "Review initial monkey patches"
```

Check the config, per-source approvals, and any todo debt into Git. After adding
or upgrading a dependency, run `check` again to surface **new identities**.
Do not rerun `init --preset current --force` as an upgrade routine: it would
approve newly observed patches without individual review.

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
identities are not reported again by default. Enable [`track_changes`](change-tracking.md) to
also review implementation changes.
