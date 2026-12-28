# Known limits

MonkeyControl reports what runtime reflection can prove and says `unknown` or
"unavailable" rather than guessing. These are its current blind spots.

## Who performed a change

[Mixin caller evidence](detection.md#who-performed-a-change) covers only
Ruby-level `include`, `prepend` and `extend` calls made after recording starts,
in the main Ractor. Mixins made earlier, in another Ractor, directly by native
code or by calling `append_features`, `prepend_features` or `extend_object`
directly stay reported, even if the owner repeats the call later (a repeat adds
nothing, so it is no evidence), as does a mixin call more than 16 frames below
its class, module or file body. Modules that a dependency's code mixes in on
the owner's behalf, such as the `ClassMethods` and dependencies of a
dependency's `ActiveSupport::Concern` the owner includes, stay reported, because
that code is among the callers. Method definitions are not recorded.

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
With `sorbet-runtime`, a gem's own `extend T::Sig` on a class it owns is not
reported. Its `sig`'d methods still are: Sorbet replaces each one with a wrapper
defined in `sorbet-runtime`, so the method is reported with that wrapper as its
source, and on a core class under `sorbet-runtime` rather than the gem that wrote
it. Sorbet's API can name the original method, but only by running the `sig`
block, which can raise, autoload application code and redefine the method, so
MonkeyControl does not call it.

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
