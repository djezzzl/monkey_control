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
classes, unloaded sources/classes, and `watch.exclude_gems` sources are skipped.
Gems merely present in the bundle but not loaded are not eligible. The
application is considered loaded after successful boot.

Approval files with a non-null `ruby` or `rails` value different from this
runtime are skipped, using exact version-string comparisons. Legacy version-1
files without runtime metadata remain valid and eligible. Todo files have no
runtime metadata; their scope is determined by the loaded source and target.
This is a scan-scope warning, not proof that a decision is unnecessary in every
environment, autoload state, or boot mode.

`unknown`, `native-extension`, and `ruby-core` entries are not considered stale:
their source cannot establish that the code responsible for a disappeared patch
loaded in this run. In particular, removal and visibility approvals attributed
to `unknown` are preserved. Review these manually when retiring them.

Preset/baseline catalogs are never reported or edited. Only approvals actually
copied into `.monkey_control/allowed/` are explicit decisions and can become
unused.

## Pruning

After checking the warnings in the intended environment:

```sh
bundle exec monkey_control review --prune
bundle exec monkey_control review --prune --gem application --class Array
bundle exec monkey_control init --force --preset none --prune
```

Both commands remove only eligible unused entries, using the same rules as
`check`. Review filters apply to pruning as well as interactive/batch decisions.
`review --prune` still walks through current findings; it does not approve them
automatically. `init --prune` retains the normal explicit-preset requirement and
requires `--force` when configuration already exists.

Unused approvals are removed from their source file; unused debt is removed from
`todo.yml`. Empty approval files remain valid version-1 files with an empty
entries array. Unchanged decision files are not rewritten: timestamps, runtime
metadata, formatting, and entry order are preserved. Boot, scan, configuration,
and preset errors occur before pruning is saved.

Human reports label unused approvals and unused todo entries separately from
active todo debt and changed implementations. JSON retains the existing
`count`/`violations` shape: unused entries have `severity: "warning"` and
`status: "stale_approval"` or `"stale_todo"`, and are included in `count`.
