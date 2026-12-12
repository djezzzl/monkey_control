# Configuration and stored decisions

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
[visibility types](detection.md#visibility-changes). `.monkey_control/todo.yml` records deferred identities
with the same fields plus `source_gem` (the source key) and `added_at`.
Use the CLI to maintain these files. Every command rejects approval, todo, and
baseline files with an unsupported `version` (only `1` or none is understood),
a missing or non-array `entries`, or malformed entries, exiting with status
**2** rather than honoring decisions it cannot interpret.

## Reinitializing

`init --force --preset <choice>` merges explicit approvals while preserving
other config settings and todo debt; an explicit preset is required even with
`--force`, and an explicit bootstrap overrides the existing setting. `none`
adds no approvals but does not revoke existing ones. Boot, scan, and preset
loading must succeed before init writes any
files. Both init and review refuse unrecognized files, directories, or symlinks
in the approval store; move those aside manually rather than overwriting them.
