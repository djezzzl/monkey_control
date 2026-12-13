# Checking and reviewing

`check` gates your application in CI; `review` records your decisions.

## `check`

```sh
bundle exec monkey_control check                  # human output (default)
bundle exec monkey_control check --format json
bundle exec monkey_control check --no-strict      # report without failing the gate
bundle exec monkey_control check --strict         # override config
```

`check` **never writes or refreshes approvals, fingerprints, config, or todo**.
It still executes application boot code, whose own side effects are outside
MonkeyControl's control.

An illustrative human report for an application patch (locations vary):

```text
✗ 1 violation(s):
  application:
    Array#example_patch  (/app/config/initializers/patch.rb:3)
```

Todo debt is listed under a `⚠ … warning(s)` heading and
[changed approvals](change-tracking.md) under `⚠ … changed approval(s)`.
A clean report is `✓ No violations found.`

JSON contains `count` and a `violations` array. Each entry has `class`, `type`,
`name`, `source_gem`, `source_location`, and `severity` (`violation` or
`warning`). Changed approvals also include `status: changed`, `implementation`,
and `previous_implementation`; unused decisions use `status: stale_approval` or
`stale_todo`; with `track_changes`, other entries may include
`implementation`.

Findings are listed in a stable order, so identical runs produce identical
reports: graded patches first, then unused decisions, each sorted by class,
type, name, source key and source location. Human output additionally groups
each section by source; `review` walks patches in the same order.

| Exit status | Meaning |
| --- | --- |
| `0` | Clean, non-strict findings, or warnings whose corresponding strict flag is false |
| `1` | Strict-mode violations, todo with `strict_todo`, changes with `strict_changes`, or unused decisions with `strict_stale` |
| `2` | Configuration, bootstrap, missing-dependency/baseline, unsupported or malformed approval/todo/baseline file, or CLI option errors |
| `3` | Unexpected failure; rerun with `--verbose` for a backtrace |

Todo warnings do not fail by default. `strict_todo: true` makes them fail only
when strict mode is also enabled. Promote debt through review when ready.

## `review`

`review` displays each identity and its source location when available:

- **a**: allow; removes the identity from todo debt if present.
- **t**: revoke any approval and defer to todo; `check` reports it as a warning.
- **s**: skip without approving.
- **q**: quit and save progress; EOF also saves.
- **?**: show help.

```sh
bundle exec monkey_control review --gem application
bundle exec monkey_control review --class Array
bundle exec monkey_control review --gem activesupport --batch allow
bundle exec monkey_control review --class Array --batch todo
bundle exec monkey_control review --all --batch allow
```

`--gem` filters by source key, including non-gem sources. Combined source/class
filters intersect. Batch `allow` or `todo` requires a nonblank `--gem` or `--class`
filter, or explicit `--all` for an unfiltered batch. See
[change tracking](change-tracking.md) for `--refresh-fingerprints` and
[unused decisions](stale-decisions.md) for `--prune`.
