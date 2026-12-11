# MonkeyControl

Make monkey patches an explicit, reviewed part of your Ruby application's
dependencies. MonkeyControl boots your application, compares the source of
methods and mixins with the source that owns their class, and reports
unapproved cross-source patches.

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

| Preset | Initial approvals | When to choose it | Availability |
| --- | --- | --- | --- |
| `none` | Nothing; every finding needs review | Review the entire existing state yourself | Free |
| `current` | All currently observed patch identities, except existing todo debt | Explicitly trust your existing state and gate future additions | Free |
| `core` | Observed identities matching the bundled Ruby-library baseline | Start with free curated Ruby-library approvals and review the rest | Free; matching runtime baseline required |
| `rails` | Observed identities matching a curated Rails baseline | Start with curated Rails approvals and review application-specific differences | **MonkeyControl Pro (paid)**; matching baseline required |

`current` is an explicit acceptance of what is loaded now, **not a curated safety
judgment**. Curated presets approve only the observed intersection with a
baseline; unused entries are never copied. MonkeyControl Pro provides paid
curated Rails baselines; the MIT-licensed free gem ships only core baselines.
Without a compatible Pro baseline loaded, `--preset rails` exits with status 2
and free alternatives, never a fallback.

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
entry point (see below). If it was not loaded during initialization, load it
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
identities are not reported again, even if an upgrade changes their implementation.

## What is detected?

MonkeyControl inspects the **loaded runtime**, not source text. It checks
instance and singleton methods, named mixins (including singleton-class mixins),
and methods in anonymous included/prepended modules, even shadowed anonymous
definitions. It compares each method or mixin's source with the class owner's
source. Application-owned classes are ignored: a gem generating methods on
your own model is not a patch to someone else's class. Application code reopening
`Array`, however, is reported. There are no broad Rails namespace exemptions.

Methods and mixins added directly to Ruby's global objects are checked too:
the top-level `main` object, `ENV`, `ARGF`, `ARGV`, `STDIN`, `STDOUT`, and
`STDERR`. Each is reported under that fixed label as its class, so
`def ENV.feature_flag` appears as `ENV.feature_flag` (`singleton_method`) and a
top-level `extend Helpers` as `main.singleton_class <- Helpers`
(`singleton_ancestor`). `$stdin`, `$stdout`, and `$stderr` are checked through
the `STD*` objects they normally refer to; a replacement stream assigned to
them is not. MonkeyControl reopens `STDOUT` to keep boot output out of the
report, and `IO#reopen` discards singleton methods, so methods defined on
`STDOUT` before the application boots (e.g. by a `RUBYOPT=-r` preload) are not
seen.
Methods can be taken away as well as added. A method plain Ruby defines on a
class (e.g. `String#squeeze` or `File.exist?`) that is missing after boot,
whether removed with `remove_method` or undefined with `undef_method`/`undef`,
is reported as `removed_instance_method` or `removed_singleton_method`.
So is an inherited method the class had in plain Ruby and newly undefines
(e.g. `class String; undef_method :tap; end`). Undefining a method the class
only gained during boot takes nothing away from plain Ruby and is not
reported: ActiveSupport, for instance, undefines its own `Object#with` on
`Integer`, `nil` and other immutable values.
Only classes plain Ruby defines and the global objects above are covered: for
other classes MonkeyControl has no record of their original methods. A removal leaves no source location,
so it is always attributed to `unknown` (approvals go to
`.monkey_control/allowed/unknown.yml`); the culprit has to be found by hand,
for example by searching dependencies for `remove_method`/`undef_method`.

### Source attribution

The public source model is `MonkeyControl::Source`, `SourceAttribution`, and
`Provenance`. Sources are identified as:

| Source key | Meaning |
| --- | --- |
| A gem name, e.g. `activesupport` | Code attributable to that gem's files |
| `application` | Code in the application, excluding nested dependency roots |
| `ruby-core` | Ruby's own code |
| `ruby-stdlib` | Code in Ruby's standard-library paths |
| `native-extension` | Native code without a more precise attributable source |
| `unknown` | Untraceable source, such as eval without a usable filename |

RubyGems/Bundler paths and Ruby source locations inform attribution. A clean
Ruby **subprocess** captures pristine Ruby methods and mixins for comparison.
Native methods have no Ruby source location: a new native method on a core
class can be reported as `native-extension`, not a guessed gem name. Ruby
reflection cannot reliably distinguish every C redefinition, particularly an
existing native method replaced by another native method.

An approval's stable identity is **class + type + name + source key**. It is
not a method-body hash or a dependency-version pin. Source locations are
review context, not part of that identity. Changed implementations of an
approved identity do **not** require reapproval, and not every dependency
upgrade will produce a finding.

Visibility-only changes to methods of classes/modules present in pristine Ruby
are separate identities. This covers methods the class defines itself and
methods it inherits (`class String; private :frozen?; end` overrides Kernel's
public `frozen?` for String only), compared with the visibility plain Ruby
gives them. An inherited method plain Ruby lacks (one a gem added to `Object`)
is compared with the visibility the class inherits at scan time. The type encodes both method kind and destination:
`instance_method_visibility_public`, `_protected`, or `_private`, and the
corresponding `singleton_method_visibility_*` types. The method name
stays unchanged. Approving a private method does not approve making it protected.
An added or redefined method is reported once, as a method patch, whose identity
(and approval) covers its visibility for as long as that definition remains. A
visibility change only becomes its own identity once the method is plain Ruby's
again.

These findings use `unknown` with no source location: reflection retains the
method body's location, not the caller of `public`, `private`, `protected`,
`module_function`, or `private_class_method`. MonkeyControl does not monkey-patch
Ruby or trace every boot-time call to guess that caller. Only the final state is
compared; temporary changes restored before scanning are invisible. Methods
inherited from anonymous modules and classes first loaded during application
boot have no visibility baseline. A same-name alias of an inherited method
(`alias_method :frozen?, :frozen?` in String) reflects exactly like a
visibility override, so it is treated as one: reported only if its visibility
differs.
Existing method/mixin detection still applies to them.
As with other runtime reflection, changing methods MonkeyControl or its
dependencies themselves need can prevent the scan from completing.

### Boot and trust

The Bundler bootstrap calls `Bundler.require`, then requires each configured
`require_paths` entry. The Rails bootstrap loads `config/environment.rb` and
calls `Rails.application.eager_load!`; `RAILS_ENV` defaults to `test` if unset.
The executable activates the target bundle before inherited Ruby preloads.
Application boot output is sent to stderr so stdout can contain the report.

`check`, `init`, and `review` are analysis commands, not installers. MonkeyControl
disables Bundler's `auto_install` during its bundle setup, even when your
configuration enables it. Missing dependencies, including a desired Bundler
version, exit with status **2** and guidance to run `bundle install` first.
Install explicitly before scanning: installing gems during analysis would
change the environment being measured.

These commands execute real application/dependency code, initializers, and
their side effects. Run them only in a **trusted project**, with an appropriate
environment. They are not a source parser or a sandbox.

## Configuration and stored decisions

An example `.monkey_control.yml` for a non-Rails application:

```yaml
preset: current
bootstrap: bundler
require_paths:
  - ./config/boot
watch:
  exclude_gems: []
strict: true
strict_todo: false
```

For Rails, use `bootstrap: rails`; its bootstrap loads the app without
`require_paths`. The preset is still your explicit choice: `none`, `current`,
`core`, or Pro's `rails`. Rails boot support is free and does not require the
paid Rails preset.

Despite its historical name, `watch.exclude_gems` accepts **source keys**, such
as `application` or a gem name. Excluded sources are ignored entirely: this
removes their patches from the gate, rather than recording reviewed approvals.

Approvals live in `.monkey_control/allowed/<source-key>.yml`. Each file contains
version/runtime metadata and `entries` with `class`, `type`, `name`, and
`source_location`. Types are `instance_method`, `singleton_method`, `ancestor`,
`singleton_ancestor`, `removed_instance_method`, `removed_singleton_method`, and the
visibility types described above. `.monkey_control/todo.yml` records deferred identities
with the same fields plus `source_gem` (the source key) and `added_at`.
Use the CLI to maintain these files. Every command rejects approval, todo, and
baseline files with an unsupported `version` (only `1` or none is understood),
a missing or non-array `entries`, or malformed entries, exiting with status
**2** rather than honoring decisions it cannot interpret.

`init --force --preset <choice>` merges explicit approvals while preserving
other config settings and todo debt; an explicit preset is required even with
`--force`, and an explicit bootstrap overrides the existing setting. `none`
adds no approvals but does not revoke existing ones. Boot, scan, and preset
loading must succeed before init writes any
files. Both init and review refuse unrecognized files, directories, or symlinks
in the approval store; move those aside manually rather than overwriting them.

## Checking and reviewing

```sh
bundle exec monkey_control check                  # human output (default)
bundle exec monkey_control check --format json
bundle exec monkey_control check --no-strict      # report without failing the gate
bundle exec monkey_control check --strict         # override config
```

An illustrative human report for an application patch (locations vary):

```text
✗ 1 violation(s):
  application:
    Array#example_patch  (/app/config/initializers/patch.rb:3)
```

A clean report is `✓ No violations found.` JSON contains `count` and a
`violations` array with `class`, `type`, `name`, `source_gem`, `source_location`,
and `severity`.

| Exit status | Meaning |
| --- | --- |
| `0` | Clean, non-strict findings, or warnings only with `strict_todo: false` |
| `1` | Strict-mode violations (including todo warnings if `strict_todo: true`) |
| `2` | Configuration, bootstrap, missing-dependency/baseline, unsupported or malformed approval/todo/baseline file, or CLI option errors |
| `3` | Unexpected failure |

`review` displays each identity and its source location when available:

- **a**: allow; removes the identity from todo debt if present.
- **t**: defer to todo; `check` reports it as a warning.
- **s**: skip without approving.
- **q**: quit and save progress; EOF also saves.
- **?**: show help.

Todo warnings do not fail by default. `strict_todo: true` makes them fail only
when strict mode is also enabled. Promote debt through review when ready.

```sh
bundle exec monkey_control review --gem application
bundle exec monkey_control review --class Array
bundle exec monkey_control review --gem activesupport --batch allow
bundle exec monkey_control review --class Array --batch todo
bundle exec monkey_control review --all --batch allow
```

`--gem` filters by source key, including non-gem sources. Combined source/class
filters intersect. Batch `allow` or `todo` requires a nonblank `--gem` or `--class`
filter, or explicit `--all` for an unfiltered batch.

### Patches loaded by tests

Boot-time `check` cannot see a file required lazily or a patch applied on first
call unless boot exercises it. The free core gem also supports an **opt-in,
one-shot post-suite scan** of the test process. It inspects the runtime the
tests leave behind instead of booting the application again.

For Minitest, add this to your test helper, loaded from the application root:

```ruby
require "minitest/autorun"
require "monkey_control/minitest"
```

Then run your suite normally, for example `bundle exec rake test`. The adapter
also works when required before `minitest/autorun`. Requiring the adapter
installs it once; ordinary `require "monkey_control"` does not enable scanning,
and no environment variable is needed. The report goes to stdout after the
suite and its `Minitest.after_run` callbacks complete; errors go to stderr.
The application root is captured when the integration is required, so a later
`Dir.chdir` does not change which configuration or decisions it reads.

The scan uses the same patch identities, source exclusions, approvals, todo
debt, and `strict`/`strict_todo` policy as `check`. It only reports: it never
creates or updates approval or todo files. Initialize and commit the project's
configuration and decisions before enabling it. An otherwise successful run
exits **1** on strict violations, or **2** on configuration/scan errors. Clean,
non-strict, or warning-only results leave a successful run successful, unless
`strict_todo` makes the warnings fail. Existing nonzero exit statuses and
uncaught exceptions are preserved, even if the scan fails too.

Other runners can explicitly `require "monkey_control/test_suite"` from the
application root and invoke `MonkeyControl::TestSuite.check` after the suite.
It returns `0`, `1`, or `2` with the semantics above, without exiting; the runner
must combine that status with its own result without replacing an existing
test failure. Optional `stdout:`, `stderr:`, and `format: :json` arguments
control reporting. The first call scans and reports; later calls return the
cached status, so do not invoke it before the suite ends. There is no automatic
RSpec integration.

This is not continuous monitoring. It covers only code actually loaded and
exercised in that process, and temporary patches restored before the scan are
invisible. Test frameworks and test helpers can introduce findings too; review
them rather than automatically approving the entire test runtime. The pristine
Ruby comparison still runs in a clean subprocess, not a second application
boot. Continuous production monitoring belongs to MonkeyControl Pro.

Parallel threads in the same process must finish before the scan. Separate
test processes need their own integration and reports; results are not merged.
Inherited hooks and explicit checks are skipped in forked children, whose
patches are not visible in the parent. Use independently started worker
processes if each worker needs coverage. `exit!`, forced termination, or a
callback that aborts Minitest's shutdown before its scan hook runs can bypass
the scan. Patches made by later process-exit handlers may also be missed.

## Curated baselines

The free gem currently ships a **Ruby 4.0 core** baseline, generated on Ruby
**4.0.10**. It covers Ruby's own libraries loaded by the tool, not arbitrary gems.
Tool support for Ruby >= 3.3 does not mean every supported runtime has a shipped
baseline. Curated **Rails baselines belong to MonkeyControl Pro (paid)** and are
not bundled in the free gem. Free Rails boot, scanning, checking, reviewing, and
your own explicit approvals remain available.

Selection prefers the closest compatible earlier-or-equal minor within the
same major (for both Ruby and Rails). Without a matching baseline, initialization
fails; there is **no silent fallback**. Explicitly choose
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

See [baseline generation and maintenance](docs/baselines.md) for the installed
`monkey_control:generate_baseline` Rake task and the user-dispatched
**Generate baselines** workflow, which generates only free core baselines.
It uploads artifacts and can optionally commit the results to the selected
branch; it does not release, tag, or merge.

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
provides an interactive development console.

## Contributing

Report bugs or propose changes at
[djezzzl/monkey_control](https://github.com/djezzzl/monkey_control).
Contributors and other community participants are expected to follow the
[Code of Conduct](CODE_OF_CONDUCT.md).

## License

Copyright Evgenii Demin. MonkeyControl's open-source core is available under
the [MIT License](LICENSE.txt).
