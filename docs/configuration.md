# Configuration and stored decisions

MonkeyControl keeps its configuration in `.monkey_control.yml` and your
decisions in `.monkey_control/`. Check all of them into Git.

## `.monkey_control.yml`

An example for a non-Rails application:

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
strict_stale: false
```

| Key | Meaning |
| --- | --- |
| `preset` | The explicit `init` choice: `none`, `current`, `ruby`, or `rails` |
| `bootstrap` | `bundler` or `rails`; see [boot and trust](boot-and-trust.md) |
| `require_paths` | Files the `bundler` bootstrap requires after `Bundler.require` |
| `watch.exclude_gems` | Source keys to ignore entirely |
| `strict` | Fail `check` (exit 1) on violations; default `true` |
| `strict_todo` | Also fail on todo debt when `strict` is on; default `false` |
| `track_changes` | Record implementation fingerprints; see [change tracking](change-tracking.md) |
| `strict_changes` | Also fail on changed approvals when `strict` is on; default `false` |
| `strict_stale` | Also fail on [unused decisions](stale-decisions.md) when `strict` is on; default `false` |

`strict`, `strict_todo`, `track_changes`, `strict_changes`, and `strict_stale` must be YAML
booleans, not strings or null; anything else exits with status **2**. The file
must be a mapping, `watch` a mapping, and `require_paths` and
`watch.exclude_gems` a string or a list of strings. Unparseable YAML, or YAML
that needs Ruby objects, also exits with status **2**.

For Rails, use `bootstrap: rails`; its bootstrap loads the app without
`require_paths`. The preset is still your explicit choice. Presets seed
approvals only during `init`; `check` and `review` use stored approvals and todo
debt.

Despite its historical name, `watch.exclude_gems` accepts **source keys**, such
as `application` or a gem name. Excluded sources are ignored entirely: this
removes their patches from the gate, rather than recording reviewed approvals.

## Approvals and todo debt

Approvals live in `.monkey_control/allowed/<source-key>.yml`. Each file contains
version/runtime metadata and `entries` with `class`, `type`, `name`, and
`source_location`. Types are `instance_method`, `singleton_method`, `ancestor`,
`singleton_ancestor`, `removed_instance_method`, `removed_singleton_method`, and
the [visibility types](detection.md#visibility-changes). With `track_changes`,
an entry may also carry an optional
[`implementation` mapping](change-tracking.md#stored-metadata).

`.monkey_control/todo.yml` records deferred identities with the same fields plus
`source_gem` (the source key) and `added_at`.

Use the CLI to maintain these files. Every command rejects approval, todo, and
baseline files with an unsupported `version` (only `1` or none is understood),
a missing or non-array `entries`, or malformed entries (including a
`source_location` that is neither null nor a `[path, line]` pair), exiting with status
**2** rather than honoring decisions it cannot interpret. Repeated saves
preserve entry order and leave unchanged approval files untouched.

Config, approval, and todo inputs must be readable regular YAML files, not
directories or other file types. Filesystem input errors (including permission
denied and non-directory path components) exit with status **2** and identify
the path to repair. Check file types and read/search permissions before retrying;
these errors are not silently ignored, and `check` does not write any files.
Missing approval directories and todo files still mean no stored decisions.

## Reinitializing

`init --force --preset <choice>` merges explicit approvals while preserving
other config settings and todo debt; an explicit preset is required even with
`--force`, and an explicit `--bootstrap` overrides the existing setting. `none`
adds no approvals but does not revoke existing ones. Boot, scan, and preset
loading must succeed before init writes any files. Both init and review refuse
unrecognized files, directories, or symlinks in the approval store; move those
aside manually rather than overwriting them.
