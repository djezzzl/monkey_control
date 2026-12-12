# Checking and reviewing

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
