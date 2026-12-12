# Known limits

MonkeyControl reports what runtime reflection can prove and says `unknown` or
"unavailable" rather than guessing. These are its current blind spots.

## Boot-time scan only

The free gem scans once, right after the application boots. Patches applied
later (by code loaded lazily on first use, inside a request, or during a test
run) are not seen. The `rails` bootstrap calls `eager_load!` to load
autoloaded code first; the `bundler` bootstrap loads only `Bundler.require`
and your `require_paths`, so require anything that patches during boot there.
Scanning after a test suite has exercised the application is a MonkeyControl
Pro feature.

Only the final state is compared: temporary changes restored before the scan
are invisible.

## Refinements

Refinements (`refine String do … end`) are not reported. They change behavior
only where activated with `using`, so they do not appear as methods on the
refined class. Tracked in [#15](https://github.com/djezzzl/monkey_control/issues/15).

## Native method replaced by native method

Native methods have no Ruby source location. A new native method on a core
class is reported as `native-extension`, but Ruby reflection cannot reliably
distinguish an existing native method replaced by another native method.
Tracked in [#17](https://github.com/djezzzl/monkey_control/issues/17).

## `STDOUT` preloads

MonkeyControl reopens `STDOUT` to keep boot output out of the report, and
`IO#reopen` discards singleton methods. Methods defined on `STDOUT` before the
application boots (e.g. by a `RUBYOPT=-r` preload) are therefore not seen.

## Core baseline and the standard library

Core baselines are generated in a fresh bundle that loads little beyond Ruby
itself. Standard libraries that patch core classes only when required (for
example `etc`, loaded by `tmpdir`, adding `IO#pathconf`) are missing from the
baseline, so `init --preset core` may leave such findings to review. Tracked in
[#30](https://github.com/djezzzl/monkey_control/issues/30).

## Attribution gaps

- Removed methods and visibility-only changes have no source location and are
  always attributed to `unknown`; see [detection](detection.md).
- Removals are detected only for classes plain Ruby defines and the global
  objects; MonkeyControl has no record of other classes' original methods.
- Implementation fingerprints have their own
  [coverage limits](change-tracking.md#coverage-limits).

## Patching MonkeyControl's own dependencies

As with other runtime reflection, changing methods MonkeyControl or its
dependencies themselves need can prevent the scan from completing.

## Ruby 3.2

Ruby 3.2 is end-of-life and reports untraceable `(eval)` source locations for
some JSON and Psych methods. Ruby 3.3+ supplies eval caller locations, allowing
baseline generation to retain strict source attribution without forcing
dependency upgrades in applications, so MonkeyControl requires Ruby >= 3.3.
