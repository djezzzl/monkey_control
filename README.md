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

- [Unused decisions](docs/stale-decisions.md): reporting and safely pruning unused approvals and todo debt.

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
identities are not reported again by default. Enable `track_changes` below to
also review implementation changes.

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
not a dependency-version pin. Source locations are review context, not part of
that identity. Optional `track_changes` stores a separate implementation
fingerprint on an approval; without it, changed bodies remain approved.
Not every dependency upgrade produces a finding.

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
track_changes: false
strict_changes: false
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

### Tracking approved implementations (opt-in)

Set `track_changes: true` to capture implementation metadata on **newly
approved methods**, through `review` or `init`. Configuration flags
`track_changes` and `strict_changes` must be YAML booleans, not strings or null.
Existing approvals without fingerprints remain valid and are **never** called
changed merely because tracking was enabled. Explicitly review them to establish
a baseline:

```sh
bundle exec monkey_control review --refresh-fingerprints --gem application
# After inspecting this source, an explicit batch refresh is also possible:
bundle exec monkey_control review --refresh-fingerprints --gem activesupport --batch allow
```

The refresh flag requires tracking to be enabled, includes existing method
approvals, and still requires an allow decision to save a fingerprint. Normal
review shows only unapproved/deferred identities and known changes.
`check` **never writes or refreshes approvals, fingerprints, config, or todo**.
It still executes application boot code, whose own side effects are outside
MonkeyControl's control.

Readable Ruby definitions are parsed with Prism and hashed using a versioned,
SHA-256 normalized AST (`prism-ast-v1`), using Prism >= 1.4. This format explicitly fixes the
**Ruby 3.3.0 grammar**, rather than following changing Prism or Ruby defaults.
Files rejected by that grammar have unavailable coverage, including otherwise
valid newer-Ruby syntax; they are never retried using a moving `latest` grammar.
The fingerprint tracks source, not changes to a newer runtime's interpretation
of unchanged source (for example, implicit `it` parameters).
Ordinary comments, whitespace, source positions, and unrelated surrounding
definitions are excluded; literal types/values/encodings, identifiers,
parameters, and semantic operators/flags are retained. Semantic magic comments,
such as frozen-string and shareable-constant directives, can affect fingerprints.
AST-distinct parentheses such as `(value)` and `(value;)` remain distinct even
where they return the same value: their distinction can affect Ruby's `defined?`
semantics, and the fingerprint does not attempt to model every execution context.
The whole defining method or
block is covered, not its enclosing file/class. Aliases retain their original
definition's location. Attribute-generated methods (`attr`, `attr_reader`,
`attr_writer`, `attr_accessor`) have unavailable coverage: a source location
cannot reliably distinguish their original implementation from an alias to a
different generated reader/writer.
Native methods use a `native-gem-v1` owning-gem-version proxy **only when the
source is already reliably attributed to a loaded gem**; this is not a native
body hash. A gem version change alone does not flag readable Ruby methods
whose normalized definitions are unchanged.

A known fingerprint difference reports **`status: changed`**, preserving the
original patch `type`, and warns by default. `strict_changes: true` makes these
findings fail only when global `strict` is enabled. `strict_todo` controls
deferred identities independently and never gates changed approvals.
Human/JSON reports and interactive review show previous/current fingerprints,
gem versions (when available), and locations. **Allow** replaces the approval
metadata without duplicating its identity; **todo** revokes its old approval
and records ordinary debt, so the deferral actually takes effect. Skip leaves
the old approval unchanged and the change will be reported next time.

Approval YAML remains schema **version 1**. Its optional `implementation`
mapping contains `fingerprint`, `version` (gem version or null), and `location`;
if coverage is unavailable it contains `unavailable` instead of `fingerprint`.
Malformed/unsupported metadata is rejected rather than silently trusted.
Repeated saves preserve entry order and leave unchanged approval files untouched.
Disabling tracking restores identity-only checking without deleting metadata.

**Coverage limits:** unreadable/missing files, unparseable Ruby, eval/IRB
pseudo-paths, ambiguous source lines (including generators nested in a method
on the same line), attribute generators and their aliases, and
unattributable native methods have no fingerprint. Multiple observed
implementations sharing one approval identity (for example, shadowed methods
in anonymous mixins) also have unavailable coverage, not a fingerprint of an
arbitrarily selected body; explicit refresh cannot establish a single-body
baseline for that identity. A tracking-enabled scan explains these limitations on stderr,
including for existing approvals. They are not falsely reported as changed,
do not independently fail the gate, and Ruby source failures **never fall back
to a gem-version-as-body fingerprint**. Most native patches on core classes
are only attributable to `native-extension`, so cannot be version-fingerprinted.
Prism normalization is not behavioral equivalence: dynamic closures, runtime
values, called helpers, external files, and native binary rebuilds at the same
gem version are not covered. Eval supplying a real filename/line cannot always
be distinguished from file-backed code; files must match the loaded code.
Mixins, removals, and visibility-only findings remain identity-based. Roll out
with warning-only tracking, explicitly refresh the approvals you can inspect,
then enable `strict_changes` once the recorded coverage is suitable.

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
| `0` | Clean, non-strict findings, or warnings whose corresponding strict flag is false |
| `1` | Strict-mode violations, todo with `strict_todo`, or changes with `strict_changes` |
| `2` | Configuration, bootstrap, missing-dependency/baseline, unsupported or malformed approval/todo/baseline file, or CLI option errors |
| `3` | Unexpected failure |

`review` displays each identity and its source location when available:

- **a**: allow; removes the identity from todo debt if present.
- **t**: revoke any approval and defer to todo; `check` reports it as a warning.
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

## Curated baselines

The free gem ships **core** baselines for Ruby **3.3**, **3.4**, and **4.0**,
generated on Ruby **3.3.14**, **3.4.13**, and **4.0.10**. They cover Ruby's own
libraries loaded by the tool, not arbitrary gems. Curated **Rails baselines belong to MonkeyControl Pro (paid)** and are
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
