# Curated baselines

A curated baseline is a list of patch identities observed in a clean
environment. `init --preset ruby` (free) or `init --preset rails`
(MonkeyControl Pro) approves only the identities you observe that also appear
in the matching baseline.

## What ships

The free gem ships **Ruby** baselines for Ruby **3.3**, **3.4**, and **4.0**,
generated on Ruby **3.3.14**, **3.4.13**, and **4.0.10**. They cover stock Ruby
and its [reviewed standard-library profiles](#reviewed-stock-library-profiles),
not arbitrary gems. Curated **Rails baselines belong to MonkeyControl Pro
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

Use the target Ruby, not the development bundle's Ruby. The shipped Ruby
snapshots' `gems` maps record the resolved dependency versions. Baselines are
observations, not compatibility claims for every dependency version or Rails
application configuration.

The installed gem exposes a standalone Rake task. No Railtie is necessary:

```ruby
# Host application's Rakefile
load Gem::Specification.find_by_name("monkey_control")
  .full_gem_path + "/lib/tasks/monkey_control.rake"
```

```sh
bundle exec rake monkey_control:generate_baseline OUTPUT=baseline.yml
```

The host bundle must include `rake` (Rails applications already do; add it to
a plain application's Gemfile). Alternatively, pass the task file directly with `rake -f`. Rails is detected by
`config/environment.rb`; `BOOTSTRAP=bundler` or `BOOTSTRAP=rails` overrides this.
Rails boot uses `RAILS_ENV` (default: `test`) and always calls `eager_load!`.
Boot failures and untraceable patches fail generation, leaving the previous
output untouched. Application patches are excluded from curated approvals.
Generate only in a **fresh** environment,
review the resulting approvals, and never curate from a production application.

Generation starts a new process using the current Ruby, removing Ruby preloads
and Bundler launcher state. It does not scan the invoking Rake/test process.
The `ruby` preset represents stock Ruby plus an explicitly reviewed set of
standard-library/default/bundled-gem requires, not only patches made by
MonkeyControl itself. It does **not** represent every gem available on RubyGems.
`STOCK_LIBRARIES=true` loads the target Ruby minor's list from
[`stock_libraries.yml`](../lib/monkey_control/baseline_generator/stock_libraries.yml)
inside the isolated worker. The list and stock gem versions are data shipped
with the tool; an unsupported Ruby minor fails instead of silently using another
version's list. The generic task without `STOCK_LIBRARIES=true` retains its minimal
boot, and Rails generation is unchanged.

Ruby baseline generation deliberately does **not** auto-require the target
Gemfile's gems. An unrelated application or third-party library cannot enter the
Ruby baseline merely by being present in that bundle. Rails, by contrast, boots the
generated app's ordinary dependencies. Native code has no source location;
its entries retain the detector's `native-extension` source, not a guessed gem.
The policy itself has no standard-library exemptions.
`init --preset ruby` copies only baseline identities actually observed in the app,
not the whole baseline. Unloaded library approvals are not written to the user's
store; unrelated application patches still need review.

## Reviewed stock library profiles

The Ruby 3.3, 3.4 and 4.0 profiles currently share these 35 safe entrypoints
(each minor has its own explicit list, so future differences are reviewable):

```text
etc tmpdir json bigdecimal/util io/console io/wait securerandom set pathname
date time digest openssl socket ipaddr yaml uri cgi erb pp prettyprint
readline monitor open-uri abbrev csv delegate expect kconv shellwords
io/nonblock prime objspace tempfile ostruct
```

These are passive requires: generation does not open a network connection,
start a debugger, launch a service, or execute a library's commands.
Examples of extensions to Ruby's core classes include `IO#pathconf` (`etc`, also loaded
by `tmpdir`), `Dir.tmpdir`/`Dir.mktmpdir`, console/wait/nonblock methods on `IO`,
numeric conversions from `bigdecimal/util`, `Array#abbrev`, CSV and shellwords
methods on `String`/`Array`, pretty-print methods, and date/time/JSON/YAML methods.
Some entries introduce no cross-source patches themselves but load their stock
dependencies; they do not authorize arbitrary code from those libraries.

Ruby's packaging differs even when requires are identical. The fresh Gemfile
declares bundled libraries **and pins their dependency closure** to shipped versions,
including defaults: otherwise Bundler can upgrade a transitive dependency
such as `forwardable`, `singleton`, or `io-console` beyond stock Ruby.
The subset packaged as **bundled** rather than default gems differs:

| Ruby | Bundled libraries declared for generation |
| --- | --- |
| 3.3 | `prime` 0.1.2 |
| 3.4 | `abbrev` 0.1.2, `bigdecimal` 3.1.8, `csv` 3.3.2, `nkf` 0.2.0, `prime` 0.1.3 |
| 4.0 | `abbrev` 0.1.2, `bigdecimal` 4.0.1, `csv` 3.3.5, `nkf` 0.2.0, `ostruct` 0.6.3, `prime` 0.1.4, `readline` 0.0.4, `reline` 0.6.3 |

The YAML also pins `forwardable`/`singleton` (Prime's dependencies) and, on 4.0,
`io-console` (ReLine's dependency). Other default gems stay undeclared so Ruby
loads its own stdlib paths rather than separate installed copies.
`date` is a default gem in all three releases; `Set` and `Pathname` are built
into Ruby 4.0 and need no gem entries there.
The baselines record actual loaded versions and patches, not a common result
assumed across Rubies.

`ostruct` is deliberately required last: it aliases the public `Object` methods
present at load time. On Ruby 4.0 this includes `pp`'s `pretty_print!` and related
aliases on `OpenStruct`. The shipped baseline covers both ordinary and reverse
load order; init still copies only aliases the app actually creates.

Generation and test CI pin Ruby **3.3.14**, **3.4.13** and **4.0.10**.
The profile data also pins generation's Rake **13.4.2**, Thor **1.5.0**, and
Prism **2.3.0** (3.3), **1.5.3** (3.4) or **1.8.2** (4.0).
Both installation and the fresh target Gemfile use these pins, retaining a
matching default gem when available. Upstream tool or Ruby patch releases do
not silently change freshness inputs; update the pins deliberately together
with the reviewed library profiles and regenerated baselines.

The initial audit used Ruby 3.3.14, 3.4.13 and 4.0.10 on Linux, isolated gem
paths containing only release-manifest bundled gems and Ruby's default gems.
It probed 75 candidate entrypoints in fresh processes and compared initially
named modules' methods and ancestry before/after requires. The selected lists
also loaded together and in reverse order, both outside Bundler and in an empty
bundle with the profile's declarations. Dependency-closure checks also verified
that resolution selected no non-stock library versions with newer installed
gems present. This is a curated entrypoint set, not
exhaustive coverage of every nested/optional file or every platform.

Deliberate exclusions:

- `debug`/`debug/start`, `irb`: debugger/session and interactive-shell setup.
- `un`, `mkmf`: command execution/argument parsing and build probes/file writes.
- `rdoc`, `rbs`, `typeprof`: documentation/type tooling, not passive runtime coverage.
- `resolv-replace`: opt-in global DNS/socket behavior replacement.
- DRb/Rinda service/command entrypoints: distributed services, not passive loading.
- `continuation`: obsolete control-flow extension; Ruby warns to use `Fiber`.
- `dbm`, `gdbm`, `readline/ext`: failed to load on all three stock Linux installs;
  stock `readline` uses the ReLine wrapper instead.
- `win32ole`: platform-specific and unavailable in the audited Linux installs.

RubyGems and Bundler are already part of generator boot, not recursively loaded
as optional libraries. Excluded/optional libraries remain detectable and can
be explicitly approved by users; the `ruby` preset never invents a fallback approval.

## Generic snapshots and baseline format

The standalone task can create local diagnostic snapshots outside the shipped
baseline directory. They are not authoritative Ruby baselines: use the manual
workflow below for every change to shipped Ruby baselines, not a separate local
regeneration recipe.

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

The manual **Generate baselines** workflow calls the shared, read-only generation
matrix against an installed gem built from the checkout (materializing its installed gemspec
for Bundler's local path source), uploads each matrix result, and
optionally commits the consolidated files to the selected branch. Only the
optional commit job has repository write permission. The matrix covers Ruby
3.3.14, 3.4.13, and 4.0.10, for the `ruby` preset only. A newly added workflow
may need to reach the default branch before GitHub offers its Run workflow
button. It does not release, tag, or merge.

## Keeping shipped baselines current

The manual **Generate baselines** workflow is the single regeneration entry
point. Run it after changing detection, provenance, scanning, bootstrap, baseline
generation, or the stock library lists; also run it when upgrading the supported
Ruby/dependency versions. Select your branch and enable `commit_baselines: true`,
then review the generated commit before requesting reviews:

```sh
gh workflow run baselines.yml --ref YOUR_BRANCH -f commit_baselines=true
```

PR and master CI call that same workflow with freshness checking enabled. Each
supported Ruby regenerates against the built, installed gem in a fresh bundle
and compares the result byte-for-byte with its shipped YAML. A mismatch prints
the diff and the command guidance; it does not rewrite baselines or auto-commit
from PR CI. The optional manual commit job alone has write permission.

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
`ruby-X.Y-rails-A.B.yml`. Registered directories augment the bundled Ruby baselines;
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
