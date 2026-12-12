# Curated baselines

A curated baseline is a list of patch identities observed in a clean
environment. `init --preset core` (free) or `init --preset rails`
(MonkeyControl Pro) approves only the identities you observe that also appear
in the matching baseline.

## What ships

The free gem ships **core** baselines for Ruby **3.3**, **3.4**, and **4.0**,
generated on Ruby **3.3.14**, **3.4.13**, and **4.0.10**. They cover Ruby's own
libraries loaded by the tool, not arbitrary gems; see
[known limits](known-limits.md#core-baseline-and-the-standard-library) for the
standard-library gap. Curated **Rails baselines belong to MonkeyControl Pro
(paid)** and are not bundled in the free gem. Free Rails boot, scanning,
checking, reviewing, and your own explicit approvals remain available.

## Selection

Selection prefers the closest compatible earlier-or-equal minor within the
same major (for both Ruby and Rails). Without a matching baseline, initialization
fails with exit status 2; there is **no silent fallback**. Explicitly choose
`init --preset current` if accepting the existing state is appropriate, or
`init --preset none` to review everything yourself.
Different dependency patch versions or application settings may still need review.

Curated baselines intentionally contain no application approvals. For example,
Rails' application-specific `ApplicationHelper` mixed into
`ApplicationController::HelperMethods` requires review.

Presets seed approvals **only during init**. Existing projects keep working:
`check` and `review` use stored approvals and todo debt, not preset baselines.
A previously initialized project with `preset: rails` does not need Pro to keep
checking or reviewing. Reinitializing with `--force` requires a fresh explicit
choice.

## Generating baselines

The generic generation task is free. It does not install or activate Pro, or
make a locally generated snapshot a Pro-curated baseline.

Use the target Ruby, not the development bundle's Ruby. The shipped core
snapshots' `gems` maps record the resolved dependency versions. Baselines are observations, not compatibility claims
for every dependency version or Rails application configuration.

The installed gem exposes a standalone Rake task. No Railtie is necessary:

```ruby
# Host application's Rakefile
load Gem::Specification.find_by_name("monkey_control")
  .full_gem_path + "/lib/tasks/monkey_control.rake"
```

```sh
bundle exec rake monkey_control:generate_baseline OUTPUT=baseline.yml
```

Alternatively, pass the task file directly with `rake -f`. Rails is detected by
`config/environment.rb`; `BOOTSTRAP=bundler` or `BOOTSTRAP=rails` overrides this.
Rails boot uses `RAILS_ENV` (default: `test`) and always calls `eager_load!`.
Boot failures and untraceable patches fail generation, leaving the previous
output untouched. Application patches are excluded from curated approvals.
Generate only in a **fresh** environment,
review the resulting approvals, and never curate from a production application.

Generation starts a new process using the current Ruby, removing Ruby preloads
and Bundler launcher state. It does not scan the invoking Rake/test process.
Core loads only the tool, Bundler, and its normal JSON, Psych, date and time
libraries: it deliberately does **not** auto-require the target Gemfile's gems.
Thus an unrelated application or third-party library cannot become a core
approval merely by being present in that bundle. Rails, by contrast, boots the
generated app's ordinary dependencies. Native code has no source location;
its entries retain the detector's `native-extension` source, not a guessed gem.
The policy itself has no standard-library exemptions.

## Reproduce the shipped core baselines

1. Make a fresh directory with a Gemfile containing `monkey_control` (a path to
   the checkout) and `rake, require: false`; run `bundle install` with the
   Bundler that the target Ruby ships (e.g. `bundle _2.5.22_ install` on Ruby
   3.3 if a newer Bundler is installed). A newer Bundler patches RubyGems
   itself, adding `bundler` entries that a default install never produces.
2. From there, run the standalone task with
   `OUTPUT=/checkout/lib/monkey_control/baselines/ruby-<minor>.yml`, using
   each target Ruby version for its corresponding core snapshot.
3. Run `bundle exec monkey_control init --preset core`, then
   `bundle exec monkey_control check --format json`.
   The core report should contain no violations. A new application patch must
   still be reported. Different dependency versions, including a non-default
   Bundler, may need review.

For private Rails baseline generation, use the same standalone task in a fresh
generated Rails app and save outside this repository's shipped baseline directory.
Application-specific patches, including `ApplicationHelper` mixed into
`ApplicationController::HelperMethods`, are excluded and require explicit review.

The combined YAML uses `version`, `ruby`, `rails`, `gems` and `entries`. Each
entry has `class`, `type`, `name`, `source_gem` (the actual Source key), and
`source_location`. Locations use `gems/name-version/...`,
`extensions/name-version/...`, or `ruby-stdlib/...`
instead of machine-specific absolute paths; native/mixin locations remain null.
Init matches the four identity fields, not source locations or line numbers.

The manual **Generate baselines** workflow performs the same recipe against
an installed gem built from the checkout (materializing its installed gemspec
for Bundler's local path source), uploads each matrix result, and
optionally commits the consolidated files to the selected branch. Only the
optional commit job has repository write permission. The matrix covers Ruby
3.3, 3.4, and 4.0, for **core only**. A newly added workflow
may need to reach the default branch before GitHub offers its Run workflow
button. It does not release, tag, or merge.

## Pro baseline-provider API

A provider gem can register its baseline directory when required:

```ruby
require "monkey_control"
MonkeyControl::Presets.register_baselines_dir(File.expand_path("baselines", __dir__))
```

The future private `monkey_control-pro` gem should do this in its entry point;
ensure that entry point is required during application boot, before init resolves
the preset (for example via Bundler's `require:` option or an explicit application
require). Merely installing a gem does not register it. No provider is downloaded,
auto-installed, or silently substituted by the free gem.

Use the existing combined YAML format and filenames `ruby-X.Y.yml` or
`ruby-X.Y-rails-A.B.yml`. Registered directories augment the bundled core files;
paths are expanded and duplicate registrations are ignored. Selection considers
all directories and chooses the closest compatible earlier-or-equal minors
within the same major. Equal-version ties prefer the first registered directory,
then later registrations, then bundled files. Register only trusted providers:
their entries become candidate approvals, not a security certification.

`Presets.baselines_dirs` returns the ordered search paths. Instances capture
these paths at construction; register before constructing a resolver.
The explicit `Presets.new(baselines_dir: path)` override searches only that
directory, useful for isolated generation and tests. Neither `check` nor `review`
resolves presets, so stored approvals continue working without a provider.
