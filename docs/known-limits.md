# Known limits

MonkeyControl reports what runtime reflection can prove and says `unknown` or
"unavailable" rather than guessing. These are its current blind spots.

## Who performed a change

[Actor evidence](detection.md#who-performed-a-change) covers only Ruby-level
calls made after recording starts, in the main Ractor. Changes made earlier,
in another Ractor, directly by native code, or hidden by a `method_added`
override that never calls `super` are attributed by location. A mixin call more than 16 frames below its class,
module or file body stays reported. A Ruby method copied with `alias_method`, the `alias`
keyword or `define_method` keeps its original location's source, because the
copying frame is often a shared helper acting for the owner (`class_attribute`).

## Boot-time scan only

The free gem scans once, right after the application boots. Patches applied
later (by code loaded lazily on first use, inside a request, or during a test
run) are not seen. The `rails` bootstrap eager loads the application and
frameworks first; the `bundler` bootstrap loads only `Bundler.require`
and your `require_paths`, so require anything that patches during boot there.
Scanning after a test suite has exercised the application is a MonkeyControl
Pro feature.

Only the final state is compared: temporary changes restored before the scan
are invisible.

## Sorbet and RBS

Static type files (RBI, RBS and Tapioca output such as `sorbet/rbi/gems`,
`dsl` and `shims`) are never loaded at runtime, so they are never reported.
`sorbet-runtime` is recognized at runtime: a gem's own `extend T::Sig` and
`sig`'d methods on classes it owns are not reported, and a `sig`'d method a
gem adds to a core class is reported under that gem. This relies on Sorbet
redefining the method from the declaration's `method_added` dispatch; a gem
that boots before recording starts, a method declared with `define_method`
rather than `def`, or a wrapper rewritten by another source falls back to the
`sorbet-runtime` attribution. So does a `sig`'d method whose wrapper is first
replaced through a Sorbet helper (`T::Utils.signature_for_method`) rather than
by calling it. Other wrapping libraries get the same credit only if they wrap
before calling `super` in `method_added`, as Sorbet does.

## Refinements

Refinements (`refine String do … end`) are not reported. They change behavior
only where activated with `using`, so they do not appear as methods on the
refined class. Tracked in [#15](https://github.com/djezzzl/monkey_control/issues/15).

## Native method replaced by native method

Native methods have no Ruby source location. A new native method on a core
class is reported as `native-extension`, but Ruby reflection cannot reliably
distinguish an existing native method replaced by another native method.
Tracked in [#17](https://github.com/djezzzl/monkey_control/issues/17).

## Ruby method replaced by native code on a gem-owned class

On classes owned by gems rather than Ruby core, a native method is attributed
to the class owner because Ruby reflection does not identify the native library
that supplied it. A different gem can therefore replace a Ruby method with
native code without producing a cross-source finding.

For example, `Oj.mimic_JSON` replaces `JSON.parse`, `generate`, `dump`, `load`,
and `pretty_generate` with native methods, but those replacements go unreported.
Other Ruby integration helpers may still be detected. A clean check does not
mean these native replacements were inspected or approved; implementation
tracking does not close this provenance gap.

## `STDOUT` preloads

MonkeyControl reopens `STDOUT` to keep boot output out of the report, and
`IO#reopen` discards singleton methods. Methods defined on `STDOUT` before the
application boots (e.g. by a `RUBYOPT=-r` preload) are therefore not seen.

## Ruby baselines and the standard library

Ruby baselines cover [reviewed stock library entrypoints](baselines.md#reviewed-stock-library-profiles),
not every optional require or platform. Patches outside that coverage may
still need review after `init --preset ruby`.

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
