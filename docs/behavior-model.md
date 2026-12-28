# Behavior model (proposed design)

**Status: proposal for maintainer review** ([#51](https://github.com/djezzzl/monkey_control/issues/51),
part of [#50](https://github.com/djezzzl/monkey_control/issues/50)). Nothing
here is implemented yet; the current rules are in [design rationale](design.md).
It will ship as a breaking minor release (0.2.0).

Today a finding means "a method or mixin whose source differs from its class
owner's source". This design changes it to "what Ruby now dispatches to,
compared with what the target had before, and who supplied it". It closes the
blind spots behind [#47](https://github.com/djezzzl/monkey_control/issues/47),
[#49](https://github.com/djezzzl/monkey_control/pull/49), `Oj.mimic_JSON` and
constants.

## Requirements

1. **Determinism.** The same runtime state gives the same findings however and
   whenever it is scanned: a boot scan (`check`), an after-boot
   `Evaluation` scan, or Pro's post-suite scan. Every piece of evidence comes
   from the scanned state itself (method tables, ancestors, constants, source
   files, `Gem.loaded_specs`, the pristine Ruby subprocess), never from when a
   hook or recorder started.
2. **Every change gets a new signature.** An approval or todo entry matches one
   exact signature. After any change (gem added or upgraded, code edited):
   - **(a) new patch:** a new unapproved finding;
   - **(b) a patch rewriting an approved one:** a new finding, and the old
     entry reported as stale;
   - **(c) removed patch:** only a stale entry.
3. **Owner versus foreign is decided from scan-time state.** Where the state
   cannot prove who made a change, the design says so and lowers severity
   instead of guessing or hiding.
4. **Read-only, fail closed, nothing hidden.** Classification orders findings
   and sets severity; it never drops one. Unreadable stored decisions exit 2.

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
  - a **method**: target, side, name. Its value is the **effective
    implementation**, the method Ruby dispatches to
    (`Module#instance_method` through prepends, the class, includes and
    superclasses), with its visibility;
  - a **mixin**: a named module directly prepended, included or extended into
    the target;
  - a **constant**: namespace and name ([#52](https://github.com/djezzzl/monkey_control/issues/52));
  - a **refinement**: a `refine` block for a target, found through
    `ObjectSpace.each_object(Refinement)`.
- **Reference state:** what the entity was without foreign code:
  pristine Ruby for classes Ruby defines, and the owner's own definitions for
  everything else (see [references](#before-and-after-references)).
- **Owner:** decided per target as today: whoever wrote most of a pristine
  class's methods (Ruby wins ties), otherwise the source of the file that
  first defined the constant, then the namespace's owner.
- **Author:** the source key of the effective implementation's file (a gem,
  `application`, `ruby-stdlib`...), `native-extension` for native code the
  owner did not have in its reference, `unknown` for removals, visibility
  changes and untraceable code.
- **Foreign change:** an entity whose effective implementation differs from the
  reference and whose author is not the owner. Only foreign changes are
  findings. Application-owned targets stay out of scope.

### Change kinds

| Kind | Meaning | Example |
| --- | --- | --- |
| `override` | The name existed in the reference; dispatch now reaches different code (a redefinition, a prepended wrapper, a native replacement) | `String#to_s` redefined; `JSON.generate` after `Oj.mimic_JSON` |
| `addition` | The name was not dispatchable on the target in the reference | `Array#custom` from a gem or the application |
| `removal` | The name dispatched in the reference and is now undefined | `undef_method :squeeze` on `String` |
| `visibility` | Same implementation, different visibility | `class String; private :frozen?; end` |
| `mixin` | A named module mixed into the target; its effects are the method entities it makes effective | `Object <- ActiveSupport::Tryable` |
| `constant` | A constant added under, or rebound in, a foreign namespace | `String::Something`; replacing `Net::HTTP` |
| `refinement` | A refinement of a foreign target (active only under `using`) | `refine(String) { def shout; end }` |

A method that resolves to a module the owner wrote (including a foreign method
shadowed by the owner's own definition) is not a change. A mixin with no effect
on dispatch, such as a module whose methods are all shadowed, is **inert**.

## Owner versus foreign

Effective implementations, their files and the owner of a target are all
observable at scan time. Who *called* `include`, `extend` or `prepend` is not:
the final state does not record it, and recording it would violate
determinism. So for mixins and wrappers the design uses one more scan-time
fact, the dependency graph in `Gem.loaded_specs`:

> A change is **declared** when its author is a direct runtime dependency of
> the target's owner gem.

A dependency does not normally know its dependents' classes, so code from a
dependency landing in a dependent's class was almost certainly put there by
the dependent. A declared change is still a finding (low severity, approvable,
covered by baselines); this rule can be wrong when a third gem mixes a shared
dependency's module into someone else's class, which is why it lowers
severity but never hides.

| Case | Treatment |
| --- | --- |
| `extend ActiveSupport::Concern` in a gem depending on `activesupport` | `mixin`, declared, low. Its effects (`append_features`, `included`, `class_methods`...) are listed under it |
| `extend T::Sig` in a gem depending on `sorbet-runtime` | `mixin` adding `sig`, declared, low |
| Sorbet `sig` wrapper on a gem's method | `override` by `sorbet-runtime` with a stable wrapper fingerprint (below); declared, low when the owner depends on `sorbet-runtime` |
| The application defines `Array#custom` | `addition` by `application`, medium: the application does not own `Array` |
| `Oj.mimic_JSON` | five `override`s on `JSON` singleton, author `native-extension`, high |
| A C extension replacing `String#upcase` | `override` only if its arity, parameters or visibility differ; otherwise a known limit ([#17](https://github.com/djezzzl/monkey_control/issues/17)) |
| A gem's `refine String` | `refinement`, low; where it is activated (`using`) is not observable |
| A gem defining `ActiveRecord::Foo` | `constant` addition, medium; rebinding an existing constant is high |

### Sorbet wrappers

`sorbet-runtime` replaces a `sig`'d method with a stub at definition time, and
the stub replaces itself with a validating wrapper on the first call. The
behavior the app declared did not change, but the dispatched code did
(experiment 4). A body fingerprint would therefore make a boot scan and a
post-suite scan disagree. An effective implementation defined in
`sorbet-runtime`'s method-wrapper files on a method the target owns gets the
fixed fingerprint `wrapper-v1:sorbet-runtime`, so both states give one
signature. The wrapped original body is not fingerprinted: sorbet only exposes
it after running the `sig` block, which is a side effect a read-only scan must
not trigger.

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

Stale entries stay scoped as today to sources that loaded and targets that
were scanned, both scan-time facts. `#call(since:)` compares two states of one
process and still reports no stale entries.

Because the fingerprint is always part of the signature, today's opt-in
`track_changes`, `strict_changes` and the `changed` status disappear: a changed
body is simply (b).

What survives and what re-triggers review:

| Change | New signature? |
| --- | --- |
| Moving a method, reformatting, comments, unrelated code in the file | No |
| Editing the body or parameters, a new gem version changing the body | Yes, (b) |
| Changing visibility of a patched method | Yes, (b) |
| The patch moving to another gem (author changes) | Yes, (b) |
| A native replacement whose arity, parameters, owner and visibility match | No (limit) |
| A body whose fingerprint is unavailable (see below) | Only if author, kind or availability reason changes (limit) |

### Fingerprints

- **Ruby methods:** today's `prism-ast-v1` normalized AST hash, extended with
  the visibility. Coverage limits stay as documented in
  [change tracking](change-tracking.md#coverage-limits); an unavailable
  fingerprint is recorded as `unavailable:<reason>` and reported, so identity
  stays deterministic but edits to that body are not caught.
- **Native methods:** `native-v1`, a hash of the defining module's label
  relative to the target, arity, `parameters`, `original_name` and visibility.
  No addresses or `Method#hash` (which differs on every run).
- **Wrappers:** fixed `wrapper-v1:<gem>` fingerprints for recognized
  self-rewriting wrappers (sorbet-runtime only, initially).
- **Mixins:** a hash of the module name, its position (prepend, include,
  extend) and its sorted effects (name, kind, effective fingerprint). An
  upgrade that changes what a mixin overrides is therefore (b).
- **Constants:** for a module value, its name; otherwise the value's class and
  the author of the assignment (`Module#const_source_location`, which is `[]`
  for native constants).
- **Anonymous modules** are labeled by their position in the target's
  ancestors, never by `inspect` (which contains an address).

## Before and after references

| Reference | What it answers | Tradeoffs |
| --- | --- | --- |
| Pristine Ruby subprocess (today) | Ruby's own classes and their native methods | Cheap and exact for core; knows nothing about gems |
| **Owner reference** subprocess | A gem-owned target as its owner defines it, by loading only the owner gem in a clean process | Catches `Oj.mimic_JSON` and other native replacements of gem code; one subprocess per owner gem that has native methods on its own targets; some gems cannot load alone, which is reported as unavailable |
| Committed snapshot | What changed since the last review | Already present as approvals (`A` above); a full dump of all behavior (~36,000 method entries on Rails, experiment 5) would churn on every owner upgrade that is not a patch |
| App without gem X | Exactly what gem X changed | One extra boot per gem; load order and optional integrations make results depend on which gems are removed |

**Recommended:** pristine Ruby for classes Ruby defines, owner references for
gem-owned targets carrying native methods, and the approval files as the
committed snapshot of accepted foreign behavior. All three are functions of
the Ruby version, the lockfile and the committed files, so they keep
determinism. `check --diff` (free) renders `S` against `A` grouped by entity,
with the `Gemfile.lock` change that introduced each difference where the
author is a gem whose version changed.

## Native code

Ruby gives native methods no source location and no stable identity across
processes. What the native fingerprint plus references cover:

- **Ruby replaced by native** (`Oj.mimic_JSON`): covered. Every `JSON` method
  goes from a `prism-ast-v1` body in `json/common.rb` to a `native-v1`
  implementation with different parameters, and the owner reference for `json`
  shows the Ruby original (experiment 1).
- **Native added to a core or gem class:** covered, as today, via the
  references.
- **Native replaced by native ([#17](https://github.com/djezzzl/monkey_control/issues/17)):**
  covered only when owner, arity, parameters or visibility differ. A C
  extension redefining `String#upcase` with the same arity `-1` is
  indistinguishable (experiment 3). `UnboundMethod#==` does tell them apart
  in-process, but only against a method captured before the change in the same
  process, which is the timing dependency requirement 1 forbids. Closing this
  needs the function pointer (a C extension), so it stays a known limit.

## Severity and ordering

Findings are ordered high, medium, low, then by signature. Every unapproved
finding gates `check`, whatever its severity.

| Severity | Changes |
| --- | --- |
| high | `override`, `removal` and `visibility` of existing behavior; constant rebinding; any change to `Object`, `Kernel`, `BasicObject`, `Module` or `Class`, and additions of hook names (`method_missing`, `respond_to?`, `respond_to_missing?`, `to_json`, `inspect`, `==`, `eql?`, `hash`) anywhere |
| medium | `addition` to a target you don't own; constants added under a foreign namespace; non-inert mixins that are not declared |
| low | declared changes, inert mixins, recognized wrappers, refinements |

`unknown` and `native-extension` authors are never declared. Being declared
makes a change low whatever its kind.

## Migration

- Release 0.2.0 with upgrade notes in the CHANGELOG and docs; no
  compatibility shim.
- Approval and todo files move to schema version 2 carrying full signatures.
  Version 1 files are rejected (exit 2) with guidance to run
  `monkey_control init --force --migrate`, which rescans and converts each v1
  entry (class, type, name, source key) to the one current signature with the
  same target, name and author. Entries with no match or several matches are
  kept as stale for review, never guessed.
- `track_changes`, `strict_changes` and the `changed` status are removed;
  `strict_stale` remains.
- Ruby and Rails baselines are regenerated with the **Generate baselines**
  workflow; freshness CI stays.
- `Violation` becomes a finding with `target`, `side`, `kind`, `name`,
  `author`, `fingerprint`, `severity`, `status`, `location` and `replaces`;
  the JSON report gets a `version` field. [Ruby API](api.md) and its semver
  note are updated.
- The native-method-owner heuristic and the Oj known limit are removed once the
  owner reference covers them.

## Free core and Pro

The free core keeps detection, classification, severity, approvals, stale
reporting, migration, baselines for Ruby and Rails, and the local `check
--diff`. MonkeyControl Pro keeps team and CI workflow on top: PR comments with
the before/after diff, SARIF, the post-suite scan, curated verdicts and
popular-gem baselines. Pro may break between the core release and its
follow-up.

Public API Pro needs:

- `Evaluation.new(app_root:, diagnostics:)`, `#call`, `#call(snapshot:)`,
  `.capture_snapshot` (post-suite);
- `Evaluation::Result#findings`, `#unused_decisions`, `#gating_findings`,
  `#failed?`, with the finding shape above;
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
| Effective resolution of every method in every target's own ancestor slice (36,174 entries) | 0.18 s |
| Prism fingerprints for **all** 36,174 entries (upper bound) | 7.5 s |
| A clean `ruby -e 'require "json"'` subprocess (one owner reference) | 0.03 s |

Only foreign entries are fingerprinted; the Rails 8.1 baseline has about
3,500 of them, so fingerprinting should stay around one second (an estimate,
not measured). Budget: at most twice today's scan time plus about a second,
which is small next to booting a large Rails app.

## Implementation order

1. **Effective resolution and classification**
   ([#53](https://github.com/djezzzl/monkey_control/issues/53)): resolve
   entities, change kinds, declared rule, sorbet wrappers, severity; findings
   still use today's identity.
2. **Constants** ([#52](https://github.com/djezzzl/monkey_control/issues/52)):
   the `constant` entity with pristine and owner references.
3. **Behavior fingerprints and references**
   ([#54](https://github.com/djezzzl/monkey_control/issues/54)):
   `native-v1`, mixin and constant fingerprints, owner references,
   `check --diff`. The `Oj.mimic_JSON` case must be fully visible.
4. **Signatures and migration**
   ([#55](https://github.com/djezzzl/monkey_control/issues/55)): schema v2,
   `--migrate`, public API and JSON report, regenerated baselines, removal of
   superseded rules, then the Pro follow-up issue.

Steps 1 and 2 are independent; 3 needs 1; 4 needs 1 to 3.

## Evidence

Scratch experiments on Ruby 3.4.13, json 2.19.5, oj 3.17.8, sorbet-runtime
0.6.13820, activesupport/rails 8.1.4.1:

1. **Oj.** Before `Oj.mimic_JSON`, `JSON.parse`, `generate`, `dump`, `load`
   and `pretty_generate` are Ruby methods in `json/common.rb` with arity `-2`
   and named parameters; afterwards they are native with arity `-1` and
   `[[:rest]]`. The native fingerprint differs for all five. Requiring `oj`
   without `mimic_JSON` changes none. A clean `require "json"` subprocess
   reports `JSON.generate` in `json/common.rb`, so the owner reference sees it.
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
4. **Sorbet.** At boot, a `sig`'d method dispatches to
   `sorbet-runtime/.../_methods.rb`; after the first call it dispatches to
   `call_validation_2_7.rb`. The prototype snapshot changed for that method
   (and for code ActiveSupport autoloaded on first use, which is a genuinely
   different state).
5. **Cost.** As in [scan cost](#scan-cost).
6. **Refinements and constants.** `ObjectSpace.each_object(Refinement)` lists a
   refinement's target, methods and source location without `using`.
   `const_source_location` returns the file for a Ruby constant and `[]` for
   `String`.

## Known limits under this model

- Native replaced by native with the same owner, arity, parameters and
  visibility.
- Bodies without a fingerprint (attribute generators, eval without a real
  file): identity is stable, edits are not caught.
- Code loaded lazily after the scan is a different state; the `bundler`
  bootstrap still scans only what boot loads.
- Where a refinement is activated, and who called `include`/`extend`.
- The declared rule trusts the dependency graph, not the call site.

## Open questions for the maintainer

1. **Declared changes:** report them as low severity (proposed), or hide them,
   as #53 allows for owner-made changes even though the owner cannot be proven?
2. **Gating by severity:** should low-severity findings gate `check` by default,
   or only with a `strict_low`-style setting?
3. **Mixin sensitivity:** include effect bodies in a mixin's fingerprint
   (proposed; an upgrade changing an approved mixin's methods is (b)), or only
   effect names, which churns less on upgrades?
4. **Shadowed foreign methods:** report them as inert (proposed) or not at all?
5. **Owner references:** run them on every scan (proposed), or cache their
   results in `.monkey_control/` keyed by Ruby version and owner gem version?
6. **Baselines and Ruby patches:** fingerprints of standard-library code can
   change between Ruby patch releases. Keep baselines per minor with every
   observed signature, or per exact patch?
7. **Sorbet originals:** accept that the wrapped original body is not
   fingerprinted, or allow an opt-in that runs `sig` blocks (not read-only)?
8. **Refinements:** report definitions as low-severity findings (proposed), or
   keep them as a known limit until #15?
