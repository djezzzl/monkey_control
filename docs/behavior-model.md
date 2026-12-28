# Behavior model (proposed design)

**Status: proposal for maintainer review** ([#51](https://github.com/djezzzl/monkey_control/issues/51),
part of [#50](https://github.com/djezzzl/monkey_control/issues/50)). Nothing
here is implemented yet; the current rules are in [design rationale](design.md).
It will ship as a breaking minor release (0.2.0).

Today a finding means "a method or mixin whose source differs from its class
owner's source". This design changes it to "what Ruby can now run for a
target, compared with what the target's owner defined, and who supplied it".
It closes the blind spots behind [#47](https://github.com/djezzzl/monkey_control/issues/47),
[#49](https://github.com/djezzzl/monkey_control/pull/49), `Oj.mimic_JSON` and
constants.

## Requirements

1. **Determinism.** The same runtime state gives the same findings however and
   whenever it is scanned: a boot scan (`check`), an after-boot
   `Evaluation` scan, or Pro's post-suite scan. Every piece of evidence comes
   from the scanned state or from pure functions of the app's inputs (Ruby
   version, `Gemfile.lock`, committed files), never from when a hook or
   recorder started.
2. **Every change gets a new signature.** An approval or todo entry matches one
   exact signature. After any change (gem added, upgraded or removed, code
   edited):
   - **(a) new patch:** a new unapproved finding;
   - **(b) a patch rewriting an approved one:** a new finding, and the old
     entry reported as stale;
   - **(c) removed patch:** only a stale entry.
3. **Owner versus foreign is decided from scan-time state.** Where that state
   cannot prove who made a change, the design says so and keeps or raises
   severity instead of guessing or hiding.
4. **Read-only, fail closed, nothing hidden.** Scans never run app code they
   would not otherwise run (no `sig` blocks, no pending `autoload`s).
   Classification orders findings and sets severity; it never drops one.
   Unreadable stored decisions exit 2.

### Why call-time recording is rejected

Closed [#49](https://github.com/djezzzl/monkey_control/pull/49) recorded who
called `include`/`extend` by hooking those calls during boot. A mixin recorded
in a boot scan was exempt there, but a process that started recording after
boot (the `Evaluation` API, Pro's post-suite scan) saw the same mixin without a
record and reported it. The same app state therefore produced different
findings, and approvals had to be duplicated "just in case". Any evidence that
exists only if a hook was installed early enough has this defect, so this
design uses none. The same rule rejects capturing core `UnboundMethod`s before
boot to compare natives in-process (see [native code](#native-code)).

## Definitions

- **Target:** a named module or class, or one of the
  [global objects](detection.md#global-objects), on its instance side or its
  singleton side.
- **Behavior entity:** something on a target that callers can observe:
  - a **method**: target, side, name. Its value is the **dispatch chain**:
    every definition of that name in the target's ancestors, nearest first
    (prepends, the target, includes, superclasses), each with its visibility.
    The head is what a call runs; the rest is reachable through `super`;
  - a **mixin**: a named module directly prepended, included or extended into
    the target;
  - a **constant**: namespace and name ([#52](https://github.com/djezzzl/monkey_control/issues/52));
  - a **refinement**: a `refine` block for a target, found through
    `ObjectSpace.each_object(Refinement)`.
- **Reference:** the target's owner-authored definitions, used to classify a
  change (override, addition, removal, visibility), never to decide whether it
  is a finding: pristine Ruby for classes Ruby defines, and a layered
  reference process for gem-owned targets (see [references](#references)).
- **Owner:** whoever wrote most of a pristine class's methods (Ruby wins ties);
  for any other target, the source of the file that defined its constant **in
  the reference**, so a later rebinding cannot change ownership; then the
  namespace's owner.
- **Author:** the source key of a definition's file (a gem, `application`,
  `ruby-stdlib`...) or of a mixin's or constant's defining file. A native
  method is the owner's when the reference has a native definition on the
  same defining module with the same arity, parameters, `original_name` and
  visibility (chain position is ignored here, so a prepended wrapper does not
  turn the original foreign), and `native-extension` otherwise. Removals,
  visibility changes and untraceable code are `unknown`.
- **Ruby's own code:** as today, a definition or mixin present in the
  pristine process belongs to the target's owner (RubyGems' `Kernel#require`,
  `DidYouMean` and `ErrorHighlight` prepended into `NameError`), and mixing a
  `ruby-core` module (`Enumerable`, `Comparable`, `Kernel`...) into any target
  is not a change. Standard-library code loaded later is not exempt:
  `Forwardable` or `Singleton` in a gem class and json's generator methods
  mixed into `Object` are findings by `ruby-stdlib`, as in today's
  baselines. Rails' own wiring of application helpers
  ([Rails helper wiring](baselines.md#rails-helper-wiring-is-not-a-patch))
  also stays out of scope.
- **Foreign definition:** a definition in a dispatch chain, a mixin, a constant
  or a refinement whose author is neither the target's owner nor covered by
  the Ruby rules above. Eligibility is provenance only: a foreign definition is
  a finding even when the reference also contains it (for example a
  dependency's mixin that the owner's own file applied). Only foreign
  definitions are findings. Application-owned targets stay out of scope.

### Change kinds

| Kind | Meaning | Example |
| --- | --- | --- |
| `override` | The name existed in the reference; the chain now contains a foreign definition (a redefinition, a prepended wrapper, a native replacement) | `String#to_s` redefined; `JSON.generate` after `Oj.mimic_JSON` |
| `addition` | The name was not dispatchable on the target in the reference | `Array#custom` from a gem or the application |
| `removal` | A definition the reference has on the target itself is missing (the name is now undefined or falls back to an inherited definition), or a name the reference could dispatch on the target is now undefined there | `undef_method :squeeze` on `String`; `remove_method :to_s` on `String`, exposing `Kernel#to_s`; `class Array; undef_method :frozen?; end` |
| `visibility` | Same chain, different visibility | `class String; private :frozen?; end` |
| `mixin` | A named module mixed into the target; its effects are the chain changes it causes | `Object <- ActiveSupport::Tryable` |
| `constant` | A constant added under, or rebound in, a foreign namespace | `String::Something`; replacing `Net::HTTP` |
| `refinement` | A refinement of a foreign target (active only under `using`) | `refine(String) { def shout; end }` |

A foreign definition below the head is **shadowed**. It is still a finding:
it is reachable whenever a definition above it calls `super` (a Prism check
of the bodies above it decides that; native bodies above it count as calling
`super`). A shadowed definition nothing above can reach, or a mixin with no
effect on any chain, is **inert**.

Definitions are judged on the module that holds them. A named mixin's
methods are that module's own (its owner wrote them); what they change on a
target is reported once, as the target's `mixin` finding listing those
effects. Definitions held by the target itself or by anonymous mixins are the
target's method entities. Every foreign definition on a target is reported
against its own entity, so editing a foreign body that the owner's method
reaches through `super` changes its signature even though the head did not
change.

## Owner versus foreign

Definitions, their files, the reference and the owner of a target are all
observable at scan time. Who *called* `include`, `extend` or `prepend` is not:
the final state does not record it, and recording it would violate
determinism. So for mixins the design uses one more scan-time fact, the
dependency graph in `Gem.loaded_specs`:

> A change is **declared** when its author is a direct runtime dependency of
> the target's owner gem.

A dependency does not normally know its dependents' classes, so code from a
dependency landing in a dependent's class was almost certainly put there by
the dependent. A declared change is still a finding (low severity, approvable,
covered by baselines). The rule can be wrong when a third gem mixes a shared
dependency's module into someone else's class, so it lowers severity only
where [severity precedence](#severity-and-ordering) allows and never hides.

| Case | Treatment |
| --- | --- |
| `extend ActiveSupport::Concern` in a gem depending on `activesupport` | `mixin`, declared, low; its effects (`append_features`, `included`, `class_methods`...) are listed under it |
| `extend T::Sig` in a gem depending on `sorbet-runtime` | `mixin` adding `sig`, declared, low |
| Sorbet `sig` on a method | Transparent: the entity is the wrapped original ([below](#sorbet-wrappers)) |
| `Kernel#require` from RubyGems; `NameError <- DidYouMean::Correctable`; a gem class including `Enumerable` | Not findings: pristine Ruby and `ruby-core` modules, as today |
| `require "json"` mixing generator methods into `Object`; a gem class extending `Forwardable` | `mixin` by `ruby-stdlib`, as today (high on `Object`, medium elsewhere) |
| The application defines `Array#custom` | `addition` by `application`, medium: the application does not own `Array` |
| `Oj.mimic_JSON` | About 20 changes on `JSON`'s singleton side and the same module functions on its instance side (overrides of `parse`, `generate`, `dump`, `load`, `pretty_generate`, `[]`, `state`...; additions such as `recurse_proc`), plus new `Object#to_json` and `Object#JSON` definitions in front of json's. Author `native-extension` for native code, `oj` for its Ruby files; high ([experiment 1](#evidence)) |
| A C extension replacing `String#upcase` | `override` only if its arity, parameters or visibility differ; otherwise a known limit ([#17](https://github.com/djezzzl/monkey_control/issues/17)) |
| A gem's `refine String` | `refinement`, low; where it is activated (`using`) is not observable |
| A gem defining `ActiveRecord::Foo` | `constant` addition, medium; rebinding an existing constant is high |

### Sorbet wrappers

`sorbet-runtime` replaces a `sig`'d method with a stub at definition time. On
the first call the stub becomes a validating wrapper, or, for
`checked(:never)` sigs, puts the original method back (experiment 4). A scan
of the dispatched code would make a boot scan and a post-suite scan disagree.

So a definition in `sorbet-runtime`'s wrapper files is replaced by the
original it wraps, read without running anything. Ruby reflection cannot
reach it from the dispatched stub; `sorbet-runtime` keeps it in private state
on `T::Private::Methods`: before the first call, the `original_method` local
of the `@sig_wrappers` entry keyed by the owner's `object_id` and the method
name; after it, the `@signatures_by_method` entry. The original is then attributed and
fingerprinted like any other definition: an owner's `sig`'d method is not a
finding, and a foreign `sig`'d patch is reported under its real author with
its real body. Both lookups read private `sorbet-runtime` state; when it does
not have the expected shape for the loaded version, the definition is reported
with an `unavailable` fingerprint rather than guessed.

## Signatures and approvals

A finding's **signature** is:

```
target, side, kind, name, author, fingerprint
```

Source locations are review context only. Approvals and todo entries store the
full signature and match it exactly. That makes requirement 2 a set
difference between the observed signatures `S` and the stored ones `A`:

- `S - A` are unapproved findings: **(a)**;
- `A - S` are stale entries: **(c)**;
- when a stale entry and a new finding share target, side, kind and name, the
  report pairs them ("replaces the approved …"): **(b)**. Pairing only
  explains; it never carries an approval over.

Every approval and todo entry records the **scan scope** it was decided in:
`boot` (decided from a boot scan by `check`, `review` or `init`) or `runtime`
(decided from an `Evaluation` of any other state, such as Pro's post-suite
scan). Stale detection never depends on how the current scan was started. A
`runtime` entry is stale only through inputs: its author gem is missing from
`Gemfile.lock`, or its entity (target, side, kind, name) is observed in this
scan with a different signature, which is case (b) and is paired as usual.
If its entity is not observed, it is out of stale scope in every scan; Pro may
report "not observed in this run" for it as its own non-gating information.
For both scopes, a file recorded for another Ruby/Rails series is out of
scope entirely, as today. A `boot` entry is in scope when
its author is not in `watch.exclude_gems` and its target was scanned. Then:

- an author that is a gem absent from `Gemfile.lock` makes the entry stale
  (the gem was removed: (c));
- an author that is a locked gem not loaded in this scan (another group,
  `require: false`) puts the entry out of scope;
- `unknown`, `native-extension`, `application` and Ruby authors are in scope
  whenever their target was scanned. Unlike today they are not exempt, so a
  vanished native or removal patch goes stale.

Both scopes can hold an entry for one entity, because a patch that only
appears after boot can shift a boot patch's chain or mixin position. An entry
is therefore never stale while its entity's observed signature is approved by
an entry of the other scope: a boot `check` leaves the `runtime` entry alone
because the `boot` entry matches, and a post-suite scan leaves the `boot`
entry alone because the `runtime` entry matches. When the observed signature
is unapproved, (b) applies to both. This depends only on the stored entries,
not on how the scan was started.

So a patch that only appears after boot (a lazily required `json/add/core`,
a native gem loaded on first use) is approved with scope `runtime` and is
neither stale nor pruned by any core scan unless its gem leaves the lockfile.
`#call(since:)` compares two states of one process and reports no stale
entries.

Because the fingerprint is always part of the signature, today's opt-in
`track_changes`, `strict_changes` and the `changed` status disappear: a changed
body is simply (b).

What survives and what re-triggers review:

| Change | New signature? |
| --- | --- |
| Moving a method, reformatting, comments, unrelated code in the file | No |
| Editing a foreign body or its parameters, including one reached only through `super` | Yes, (b) |
| A gem upgrade changing a foreign body | Yes, (b) |
| Changing visibility of a patched method | Yes, (b) |
| A Ruby patch moving to another gem (author changes) | Yes, (b) |
| A gem removed with its patches | Yes, (c) |
| A native patch moving to another gem, or its C body changing, with the same arity, parameters and visibility | No (limit: native code has no gem identity) |
| A body whose fingerprint is unavailable (see below) | Only if author, kind or availability reason changes (limit) |

### Fingerprints

- **Ruby methods:** today's `prism-ast-v1` normalized AST hash, extended with
  the visibility and the definition's position in the dispatch chain (0 for
  the head), so reordering definitions, for example swapping two mixins under
  a method that calls `super`, is (b). Coverage
  limits stay as documented in
  [change tracking](change-tracking.md#coverage-limits); an unavailable
  fingerprint is recorded as `unavailable:<reason>` and reported.
- **Native methods:** `native-v1`, a hash of the defining module's label
  relative to the target, arity, `parameters`, `original_name`, visibility
  and chain position.
  No addresses or `Method#hash` (which differs on every run).
- **Mixins:** a hash of the module name, its position (prepend, include,
  extend), its position among the target's mixins on that side, and its
  sorted effects (name, kind, fingerprint including chain position). An
  upgrade or a reordering that changes what a mixin overrides is therefore
  (b).
- **Constants:** enumerated with `constants` and `autoload?`; a pending
  autoload is recorded as `autoload:<path>` and never resolved. Values are
  read with `const_get` only once loaded. `nil`, booleans, numbers, Symbols
  and Strings are digested by value; a module value by its name plus the
  fingerprints of its definition file and location (so a replacement class
  keeping the original's name still differs); any other value by its class
  and the assignment's author, recorded as value coverage `unavailable`.
- **Anonymous modules** are labeled by their position in the target's
  ancestors, never by `inspect` (which contains an address).

## References

| Reference | What it answers | Tradeoffs |
| --- | --- | --- |
| Pristine Ruby subprocess (today) | Ruby's own classes, methods and constants | Cheap and exact for core; knows nothing about gems |
| **Layered reference process** | Every gem-owned target as its owner defines it | One extra process per scan (or a cache); gems that cannot load out of the app's order are reported unavailable |
| Committed full-behavior snapshot | What changed since the last review | A dump of all behavior (~36,000 method entries on Rails, experiment 5) churns on every upgrade of code that is not a patch; approvals already record what is accepted |
| App without gem X | Exactly what gem X changed | One extra boot per gem; results depend on which gems are removed together |

**Recommended:** pristine Ruby for classes Ruby defines, the layered reference
process for gem-owned targets, and the approval files as the committed record
of accepted foreign behavior.

The **layered reference process** runs under the app's Bundler setup and
`Gemfile.lock`. It loads the loaded gems in dependency order (dependencies
first, ties broken by name). For each gem it requires the files that define
that gem's targets in the app process (taken from definition and
`const_source_location` files), then records those targets before any
dependent gem loads. The layer keeps two things for those targets:

- the full dispatchability and visibility of every name (including methods
  from mixins of the gem's dependencies), used only to classify a change as
  override or addition and to detect removals and visibility changes;
- the bodies authored by that gem (or by Ruby, for pristine targets), used to
  decide that a native method is the owner's.

Neither ever makes a foreign definition a non-finding: earlier gems can reach
the targets through load hooks (`ActiveSupport.on_load`, `inherited`,
`included`...), and whatever they contribute is still foreign. The reference
therefore holds the owner's own behavior, including pure-Ruby
methods that a foreign redefinition or `undef_method` erased in the app
process. If requiring a gem's files fails, or loads a gem that is not its
dependency, that gem's reference is `unavailable`: its targets' uncertain
changes are classified `override` (high), and removals and visibility changes
on them are not reported (a known limit) rather than guessed.

All references are functions of the Ruby version, the lockfile and the
installed files, so they keep determinism. `check --diff` (free) renders `S`
against `A` grouped by entity, with the `Gemfile.lock` change that introduced
each difference where the author is a gem whose version changed.

## Native code

Ruby gives native methods no source location and no stable identity across
processes. What the native fingerprint plus references cover:

- **Ruby replaced by native** (`Oj.mimic_JSON`): covered. Each replaced `JSON`
  method goes from a `prism-ast-v1` body in `json/common.rb` to a `native-v1`
  definition with different parameters, and the `json` layer of the reference
  still has the Ruby original (experiment 1).
- **Native added to a core or gem class:** covered via the references.
- **Native replaced by native ([#17](https://github.com/djezzzl/monkey_control/issues/17)):**
  covered only when owner, arity, parameters or visibility differ. A C
  extension redefining `String#upcase` with the same arity `-1` is
  indistinguishable (experiment 3). `UnboundMethod#==` does tell them apart
  in-process, but only against a method captured before the change in the same
  process, which is the timing dependency requirement 1 forbids. Closing this
  needs the function pointer (a C extension), so it stays a known limit, as
  does attributing native code to a specific gem.

## Severity and ordering

Findings are ordered high, medium, low, then by signature. Every unapproved
finding gates `check`, whatever its severity. The first matching row wins:

| Severity | Changes |
| --- | --- |
| high | anything on `Object`, `Kernel`, `BasicObject`, `Module` or `Class` (including refinements and inert mixins); any definition of a hook name (`method_missing`, `respond_to?`, `respond_to_missing?`, `to_json`, `inspect`, `==`, `eql?`, `hash`) |
| low | declared changes, inert definitions and mixins, refinements |
| high | `override`, `removal` and `visibility`, including a mixin with any such effect (a foreign `prepend` wrapping `String#upcase`); constant rebinding |
| medium | `addition` to a target you don't own, including a mixin whose effects are only additions; constants added under a foreign namespace |

`unknown` and `native-extension` authors are never declared. A mixin is graded
by its effects, like a direct definition with the same effects; the hook-name
rule applies to them too.

## Migration

- Release 0.2.0 with upgrade notes in the CHANGELOG and docs; no
  compatibility shim.
- Approval and todo files move to schema version 2 carrying full signatures.
  Version 1 files are rejected (exit 2) with guidance to run
  `monkey_control init --force --migrate`. It rescans and converts each v1
  entry (class, type, name, source key) only to a current signature with the
  same target, side and entity category (the v1 `type`), the same name and the
  same author, and only when there is exactly one. When the v1 entry carries
  an `implementation.fingerprint`, it must equal the current body's;
  otherwise the current finding stays unapproved and the old entry stale.
  Entries without fingerprint evidence are converted and listed in the
  migration summary for review. Converted entries get scan scope `boot`.
  Nothing is guessed.
- `track_changes`, `strict_changes` and the `changed` status are removed;
  `strict_stale` remains.
- Ruby and Rails baselines are regenerated with the **Generate baselines**
  workflow; freshness CI stays.
- `Violation` becomes a finding with `target`, `side`, `kind`, `name`,
  `author`, `fingerprint`, `severity`, `status`, `location` and `replaces`;
  the JSON report gets a `version` field. [Ruby API](api.md) and its semver
  note are updated.
- The native-method-owner heuristic, the Oj known limit and the stale
  exemptions are removed.

## Free core and Pro

The free core keeps detection, classification, severity, approvals, stale
reporting, migration, baselines for Ruby and Rails, and the local `check
--diff`. MonkeyControl Pro keeps team and CI workflow on top: PR comments with
the before/after diff, SARIF, the post-suite scan, curated verdicts and
popular-gem baselines. Pro may break between the core release and its
follow-up.

Public API Pro needs:

- `Evaluation.new(app_root:, diagnostics:)`, `#call`, `#call(snapshot:)`,
  `#call(snapshot:, since:)` and `.capture_snapshot` (post-suite);
- `Evaluation::Result#findings`, `#violations`, `#unused_decisions`,
  `#gating_findings`, `#failed?`, with the finding shape above;
- `Finding#signature` (stable string) and `Finding#replaces` for (b);
- a versioned JSON report, so a PR job can diff base and head reports by
  signature without loading both runtimes;
- `Presets.register_baselines_dir`.

## Scan cost

Measured on Ruby 3.4.13 with Rails 8.1 frameworks eager loaded (3,983
modules), excluding boot:

| Step | Time |
| --- | --- |
| Today's `Scanner` | 0.17 s |
| Resolving every method in every target's own ancestor slice (36,174 entries) | 0.18 s |
| Prism fingerprints for **all** 36,174 entries (upper bound) | 7.5 s |

Only foreign definitions are fingerprinted; the Rails 8.1 baseline has about
3,500 of them, so fingerprinting should stay around a second (an estimate).
The layered reference process costs about one more load of the bundle's gems
without the app, which was not measured; budget it at no more than one extra
`Bundler.require`. If that is too slow for `check`, references can be cached
outside the repository, keyed by Ruby version and lockfile digest (open
question 5).

## Implementation order

1. **Dispatch chains and classification**
   ([#53](https://github.com/djezzzl/monkey_control/issues/53)): entities,
   change kinds, shadowed and inert, declared rule, sorbet transparency,
   severity; findings still use today's identity.
2. **Constants** ([#52](https://github.com/djezzzl/monkey_control/issues/52)):
   the `constant` entity, autoload handling, value fingerprints.
3. **Fingerprints and references**
   ([#54](https://github.com/djezzzl/monkey_control/issues/54)): `native-v1`,
   mixin and constant fingerprints, the layered reference process,
   `check --diff`. The full `Oj.mimic_JSON` case must be visible.
4. **Signatures and migration**
   ([#55](https://github.com/djezzzl/monkey_control/issues/55)): schema v2,
   stale scoping, `--migrate`, public API and JSON report, regenerated
   baselines, removal of superseded rules, then the Pro follow-up issue.

Steps 1 and 2 are independent; 3 needs 1 (and 2 for constant references); 4
needs 1 to 3.

## Evidence

Scratch experiments on Ruby 3.4.13, json 2.19.5, oj 3.17.8, sorbet-runtime
0.6.13820, activesupport/rails 8.1.4.1:

1. **Oj.** `Oj.mimic_JSON` turns `JSON.parse`, `generate`, `dump`, `load`,
   `pretty_generate` and the other module functions from Ruby in
   `json/common.rb` (arity `-2` or `-1`, named parameters) into native methods
   (arity `-1`, `[[:rest]]`) on both sides of `JSON`; adds `recurse_proc` on
   both sides and instance-side `[]`, `create_id`, `create_id=` and `state`;
   moves accessors such as `JSON.parser` to oj's Ruby `json.rb`; and puts
   native `Object#to_json` and `Object#JSON` in front of json's. The
   native fingerprint differs for each replaced method. Plain `require "oj"`
   changes none. A clean `require "json"` reports `JSON.generate` in
   `json/common.rb`.
2. **Stability.** A prototype behavior snapshot (17,743 entries: ActiveSupport,
   Oj mimic, a sorbet `sig`, `Array#custom`, a Concern) gave the same digest in
   two separate processes, and within one process for a scan right after boot
   and a later scan after calling `JSON.generate`, `JSON.parse`,
   `Array#custom` and `String#squish`, `GC.start` and a sleep. Editing one
   method body of the prototype between runs changed exactly that one entry.
3. **Native replaced by native.** A small C extension redefining `String#upcase`
   with arity `-1` leaves owner, arity, parameters, `original_name` and source
   location unchanged. `UnboundMethod#==` against a pre-captured method is
   `false`, and `UnboundMethod#hash` differs between two runs of plain Ruby.
4. **Sorbet.** At boot, `sig`'d methods dispatch to sorbet-runtime's
   `_methods.rb`; after the first call a checked method dispatches to
   `call_validation_2_7.rb` and a `checked(:never)` one to its original file.
   Before the call, the `original_method` local of the matching
   `T::Private::Methods` `@sig_wrappers` entry has the original location,
   read without running the `sig` block; the dispatched stub itself does not
   expose it.
5. **Cost.** As in [scan cost](#scan-cost).
6. **Refinements and constants.** `ObjectSpace.each_object(Refinement)` lists a
   refinement's target, methods and source location without `using`.
   `const_source_location` returns the file for a Ruby constant and `[]` for
   `String`.

## Known limits under this model

- Native replaced by native with the same owner, arity, parameters and
  visibility, and attributing native code to a specific gem.
- Bodies without a fingerprint (attribute generators, eval without a real
  file), and constant values other than plain literals and modules: identity
  is stable, edits are not caught.
- Gems whose layered reference is unavailable: removals and visibility
  changes on their targets.
- Code loaded lazily after the scan is a different state; the `bundler`
  bootstrap still scans only what boot loads.
- Where a refinement is activated, and who called `include`/`extend` (the
  declared rule trusts the dependency graph instead).
- Sorbet transparency reads private `sorbet-runtime` state and degrades to
  `unavailable` when that changes.
- A `runtime` entry whose whole entity disappears while its gem stays locked
  is not reported stale by the core (case (c) only through the lockfile), and an
  entry decided in a `runtime` scan for a patch boot also produces stays
  scoped `runtime` until it is re-approved from a boot scan.
- One entity can need two approvals, one per scope, when a runtime-only patch
  shifts a boot patch's position; neither goes stale while the other matches,
  so an obsolete one of the pair is only found once neither matches.

## Open questions for the maintainer

1. **Declared changes:** report them as low severity (proposed), or hide them,
   as #53 allows for owner-made changes even though the owner cannot be proven?
2. **Gating by severity:** should low-severity findings gate `check` by default
   (proposed), or only with a setting?
3. **Mixin sensitivity:** include effect fingerprints in a mixin's signature
   (proposed; an upgrade changing an approved mixin's methods is (b)), or only
   effect names, which churns less on upgrades?
4. **Shadowed definitions:** report unreachable ones as inert (proposed) or not
   at all?
5. **Layered reference cost:** run it on every scan (proposed), or cache it
   outside the repository keyed by Ruby version and lockfile digest?
6. **Baselines and Ruby patches:** fingerprints of standard-library code can
   change between Ruby patch releases. Keep baselines per minor with every
   observed signature, or per exact patch?
7. **Sorbet:** accept reading private `sorbet-runtime` state for transparency
   (proposed), or treat `sig` wrappers as plain overrides by `sorbet-runtime`?
8. **Refinements:** report definitions as low-severity findings (proposed), or
   keep them as a known limit until [#15](https://github.com/djezzzl/monkey_control/issues/15)?
9. **Scan scope:** record `boot` or `runtime` on each decision, with
   `runtime` entries going stale only through the lockfile or a changed
   signature on an observed entity (proposed), or keep
   one scope and accept that boot `check` reports post-suite-only approvals as
   stale? With two scopes one entity may need a `boot` and a `runtime`
   approval when positions differ between the states.
