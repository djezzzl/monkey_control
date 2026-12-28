# Ruby API

MonkeyControl's command line is built on a small Ruby API. Use it to run the
same evaluation as `monkey_control check` inside a process you control, such
as a test suite that is already loaded, and to format or gate its findings.

## Evaluating a runtime

```ruby
require "monkey_control"

evaluation = MonkeyControl::Evaluation.new(app_root: Dir.pwd, diagnostics: $stderr)
result = evaluation.call
MonkeyControl::Reporter.new(io: $stdout, format: :json).report(result.findings)
exit(result.failed? ? 1 : 0)
```

That is exactly what `check --format json` does, and `check`, `review` and
`init` all run through `Evaluation`, so the API cannot drift from them.

- `Evaluation.new(app_root: Dir.pwd, diagnostics: $stderr)` loads and validates
  `.monkey_control.yml`, the approvals and the todo debt under `app_root` once;
  every `#call` grades against those decisions. It never writes files. Bundler
  still finds the Gemfile from `BUNDLE_GEMFILE` or the current directory, so
  evaluate from `app_root`.
- `#call` with no arguments boots the application with its configured
  bootstrap and scans it, as `check` does. While booting, `STDOUT` and
  `$stdout` are redirected to `diagnostics`, which must then be an `IO` (such
  as `$stderr` or a `File`); anything else raises `ArgumentError` before
  booting.
- `#call(snapshot:)` evaluates a runtime captured earlier in this already
  loaded process, without booting anything.
- `#call(since:)` reports only findings that the `since` snapshot did not
  already have. A finding counts as new when its class, type, name, source key
  or source location differs, so a method redefined at a new location is
  reported; one redefined at the same location is not. Unused decisions are
  not reported, since an incomplete runtime cannot show a decision is unused.
- `Evaluation.capture_snapshot` captures this process's runtime. Treat the
  snapshot as opaque, and use it only in the same process and MonkeyControl
  version. Its first call also starts
  [recording who performs](detection.md#who-performed-a-change) later changes.
- `diagnostics` also receives change-tracking notices for the evaluated
  snapshot; for those, any object responding to `puts` works.
- A snapshot records classes, their methods, mixins and source locations.
  Evaluating it still reads some facts live: which file first defined a
  constant (class ownership) and, with `track_changes`, method source for
  fingerprints. Evaluate soon after capturing, in a process that has not
  since rebound those constants or rewritten those files.

Errors are raised, never turned into an empty result: `ConfigError` for
configuration or stored decisions, `BootstrapError` when booting fails,
`BaselineNotFoundError` for a missing baseline, and `Error` (their superclass)
for other MonkeyControl failures, such as a failed pristine Ruby capture.
Other exceptions, such as Bundler's, propagate unchanged.

### Observing a test suite

Snapshot an early state, run the code, then evaluate only what it added:

```ruby
evaluation = MonkeyControl::Evaluation.new(app_root: app_root)
initial = MonkeyControl::Evaluation.capture_snapshot
# ... run the test suite ...
result = evaluation.call(snapshot: MonkeyControl::Evaluation.capture_snapshot, since: initial)
```

## Results

`Evaluation::Result` exposes the following. `violations` and
`unused_decisions` are each sorted by class, type, name, source key, source
location and status, so identical runs list findings in the same order.

| Method | Returns |
| --- | --- |
| `violations` | Graded patches: unapproved, todo debt (`severity: :warning`), and changed approvals (`status: :changed`) |
| `unused_decisions` | Approvals and todo entries that matched no patch (`status: :stale_approval` or `:stale_todo`) |
| `findings` | `violations + unused_decisions`, what `check` reports, in its order |
| `gating_findings` | Findings that fail under the `strict_todo`, `strict_changes` and `strict_stale` settings |
| `failed?(strict: nil)` | Whether `check` would exit 1; `strict:` overrides the configured `strict` |

Each finding is a `MonkeyControl::Violation` with readers `class_name`,
`type`, `name`, `source_gem` (the source key), `source_location` (`[path,
line]` or `nil`), `severity` (`:violation` or `:warning`), `status`
(`:unapproved`, `:changed`, `:stale_approval` or `:stale_todo`), and
`implementation` and `previous_implementation` (fingerprint hashes or `nil`).
`type` is one of `Violation::VALID_TYPES`: `instance_method` and
`singleton_method` name a method, `ancestor` and `singleton_ancestor` a module,
and removal and visibility types a method. Two findings are equal when their
decision identity (class, type, name, source key) is equal. `Violation.new`
takes the same names as keywords, with `status`, `implementation` and
`previous_implementation` optional.

## Reporting

`Reporter.new(io:, format: :human | :json).report(findings)` writes the
[`check` report](checking-and-reviewing.md#check). The JSON document and exit
statuses described there are the machine interface; human output is not.
Other formats are built from the findings by the caller; there is no format
registry.

## Baseline providers

`MonkeyControl::Presets.register_baselines_dir(path)` adds a directory of
curated baselines; see [curated baselines](baselines.md).

## Compatibility

The public API is `Evaluation` (`.new(app_root:, diagnostics:)`, `#call`,
`.capture_snapshot`), `Evaluation::Result`, `Violation`, `Reporter`, the error
classes, `Presets.register_baselines_dir`, `VERSION`, the CLI, its JSON
report and exit statuses, and the documented configuration, approval, todo and
baseline files.

Everything else is internal even when Ruby lets you call it, including the
CLI classes, `Scanner`, `Snapshot` and its layout, `PristineRuby`, `Policy`,
`Provenance`, `SourceAttribution`, `Source`, `Bootstrap`, `Config`,
`Allowlist`, `Todolist`, `StaleDecisions`, `Implementation` internals and the
other `Evaluation` keywords. The source keys listed in
[source attribution](detection.md#source-attribution) are public data.

Before 1.0, every 0.x.y release keeps the public API, the JSON report and the
readable file formats compatible with earlier releases of the same 0.x series;
a breaking change needs the next minor version (0.2.0) with migration notes.
Depend on `~> 0.1.0` (or the release that introduced an API you use). Unknown
additional JSON fields should be ignored. A new finding `type` or `status`
changes meaning, so it also needs a new minor version; consumers should reject
values they do not know rather than guess.
