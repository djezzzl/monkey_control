# Unused approvals and todo entries

When a patch disappears, its explicit approval or todo entry can outlive it.
`check` reports these entries as warnings. It never edits either decision file.
Warnings do not fail CI by default, even with `strict_todo: true`.

To fail checks on unused decisions, set this in `.monkey_control.yml`:

```yaml
strict_stale: true
```

Like other strict gates, this requires `strict: true` (the default).
`check --no-strict` overrides all strict gates. `strict_stale` must be a boolean.

## What counts as unused?

The scan compares **all observed patch identities**, including already approved
patches and todo debt, against explicit decisions. An identity includes the
class, patch type, method or module name, and source key; source locations and
fingerprints do not affect whether a decision is used.

An entry is eligible only when its source loaded during this run, its target
class was scanned, and that class is owned by another party. Application-owned
classes, uncertain target ownership, unloaded sources/classes, and
`watch.exclude_gems` sources are skipped.
Gems merely present in the bundle but not loaded are not eligible. The
application is considered loaded after successful boot.

Approval files with a non-null `ruby` or `rails` value from a different
major.minor release than this runtime are skipped (for example, a file recorded
on Ruby `3.4.1` stays in scope on `3.4.7` but not on `3.5.0`). Patch upgrades
therefore keep warnings working, while multi-Ruby/Rails CI only evaluates files
from its own minor release. Legacy version-1
files without runtime metadata remain valid and eligible. Todo files have no
runtime metadata; their scope is determined by the loaded source and target.
This is a scan-scope warning, not proof that a decision is unnecessary in every
environment, autoload state, or boot mode.

Runtime changes do not automatically retag untouched files: this prevents an
old minor release's approvals from suddenly becoming prune candidates in a new
one. Inspect an old file before deliberately removing/updating its `ruby` or
`rails` metadata to evaluate its explicit decisions in the new environment.

`unknown`, `native-extension`, and `ruby-core` entries are not considered stale:
their source cannot establish that the code responsible for a disappeared patch
loaded in this run. In particular, removal and visibility approvals attributed
to `unknown` are preserved. Review these manually when retiring them.

## Preset approvals are managed silently

Preset/baseline catalogs are never reported or edited. Initialization still
copies **only the observed intersection** with the selected core or Rails
baseline, not the entire catalog. Copied approvals carry `origin: core` or
`origin: rails` in the existing version-1 format.

These library-managed approvals never appear as unused in `check`, and never
fail `strict_stale`. At the end of **every successful initialization**, unused
preset-origin approvals in the compatible, non-excluded scope are automatically
removed, without requiring `--prune` or emitting redundant-decision warnings.
Review also silently maintains them,
honoring `--gem` and `--class`. Unlike explicit decision pruning, this cleanup
can remove unused preset entries for unloaded sources: initialization can
regenerate library defaults from the selected baseline. Excluded sources and
files recorded for another runtime are retained, not treated as absent.

New manual approval through review, or initialization with `current`, records
`origin: explicit`. It remains user-owned and eligible for stale reporting even
when its identity also appears in a baseline. Presets never create todo debt.
Refreshing fingerprints or re-approving an existing approval preserves its
origin exactly, including an unclassified legacy origin. If duplicate entries
share an identity, any explicit entry takes
precedence: automatic preset cleanup neither removes nor replaces that
identity, and only its explicit entries can produce stale warnings. Policy and
review also select the explicit entry's fingerprint regardless of file order.

Legacy files without `origin` are supported. With a configured curated preset,
identities matching its compatible baseline are treated as preset-managed and
tagged on the next write; unused ones are silently removed. If that baseline
is unavailable (for example after a Rails upgrade to an unsupported series), unclassified legacy approvals
are retained without stale warnings rather than guessing their origin. New
`origin: explicit` approvals still report normally. Initialization still fails
if its required curated baseline is unavailable; optional provenance lookup
does not approve anything or provide a Rails fallback.

Migration updates each entry in place, preserving duplicate entries, their
order, and the fingerprint chosen by the identity index. Automatic cleanup
removes only the managed entry itself, retaining unclassified legacy duplicates
when their baseline is unavailable.

Old files cannot reveal whether a matching approval was manually created or
copied. To retain manual ownership, mark it `origin: explicit`. If configuration
was switched away from a curated preset before this feature, run initialization
with the original preset while its baseline is available to classify legacy
approvals. No-op files retain their formatting and metadata after migration.

## Pruning

After checking the warnings in the intended environment:

```sh
bundle exec monkey_control review --prune
bundle exec monkey_control review --prune --gem application --class Array
bundle exec monkey_control init --force --preset none --prune
```

Both commands prune only eligible unused **explicit** entries, using the same
rules as `check`, in addition to automatic preset maintenance. Review filters
apply to both kinds of cleanup as well as interactive/batch decisions.
`review --prune` still walks through current findings; it does not approve them
automatically. `init --prune` retains the normal explicit-preset requirement and
requires `--force` when configuration already exists.

Unused approvals are removed from their source file; unused debt is removed from
`todo.yml`. Empty approval files remain valid version-1 files with an empty
entries array. Unchanged decision files are not rewritten: timestamps, runtime
metadata, formatting, and entry order are preserved. Boot, scan, configuration,
and preset errors occur before pruning is saved.

Invalid stored patch types or approval origins are configuration errors (exit
status 2), not unexpected crashes or trusted approvals.

Human reports label unused approvals and unused todo entries separately from
active todo debt and changed implementations. JSON retains the existing
`count`/`violations` shape: unused entries have `severity: "warning"` and
`status: "stale_approval"` or `"stale_todo"`, and are included in `count`.
