# Generating curated baselines

Use the target Ruby, not the development bundle's Ruby. The shipped core snapshots
were generated with Ruby **3.3.14**, **3.4.13**, and **4.0.10**; the Rails snapshot
uses Ruby **4.0.10** and Rails **8.1.4.1**. Their `gems` maps record the resolved
dependency versions. They are observations, not compatibility claims for every
dependency version or Rails application configuration.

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

## Reproduce the shipped files

1. Make a fresh directory with a Gemfile containing `monkey_control` (a path to
   the checkout) and `rake, require: false`; run `bundle install`.
2. From there, run the standalone task with
   `OUTPUT=/checkout/lib/monkey_control/baselines/ruby-<minor>.yml`, using
   each target Ruby version for its corresponding core snapshot.
3. In a separate Rails 8.1 generator bundle, run
   `bundle exec rails new /fresh/app --minimal --skip-bundle --skip-git`.
   Add the checkout's `monkey_control` path to that app's Gemfile and bundle.
4. From the generated app, run the standalone task with
   `OUTPUT=/checkout/lib/monkey_control/baselines/ruby-4.0-rails-8.1.yml`.
5. In both environments, run `bundle exec monkey_control init --preset core`
   (or `rails`), then `bundle exec monkey_control check --format json`.
   The core report should contain no violations. Rails application-specific
   patches, including `ApplicationHelper` mixed into the framework-generated
   `ApplicationController::HelperMethods`, require explicit review. A new
   application patch must still be reported. Different dependency versions
   may need review.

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
3.3, 3.4, and 4.0, both without Rails and with Rails 8.1. A newly added workflow
may need to reach the default branch before GitHub offers its Run workflow
button. It never merges a PR.
