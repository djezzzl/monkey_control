# What is detected

MonkeyControl inspects the **loaded runtime**, not source text. It checks
instance and singleton methods, named mixins (including singleton-class mixins),
and methods in anonymous included/prepended modules, even shadowed anonymous
definitions. It compares each method or mixin's source with the class owner's
source. Application-owned classes are ignored: a gem generating methods on
your own model is not a patch to someone else's class. Application code reopening
`Array`, however, is reported. There are no broad Rails namespace exemptions;
the one Rails-specific rule is that Rails' own wiring of your helpers into
controllers' generated helper modules is not a patch (see
[Rails helper wiring](baselines.md#rails-helper-wiring-is-not-a-patch)).

Only the loaded runtime counts: static type files such as RBI, RBS and Tapioca
output are never reported (see [Sorbet and RBS](known-limits.md#sorbet-and-rbs)).

See [known limits](known-limits.md) for what runtime reflection cannot see.

## Who performed a change

From just before boot, MonkeyControl also records which code called
`include`, `prepend` or `extend`, and reads the call stack of `method_added`
callbacks. It never wraps `define_method`, `alias_method` or `def`, so
visibility and `module_function` behave exactly as in plain Ruby; its one
hook, prepended to `Module`, is excluded from the scan.

- A gem mixing a dependency's module into a class it owns (`extend T::Sig`)
  is not reported. Every frame from the call up to the enclosing class,
  module or file body must be the owner's, so another gem calling an owner
  helper such as `Model.plugin(Foreign)` is still reported, as is any other
  source mixing in the same module, including through
  `singleton_class.include`. A block counts as the code that runs it, so an
  owner's `include` inside another gem's hook (`ActiveSupport.on_load`) is
  reported too.
- A wrapper made from the `method_added` dispatch of the method's own
  declaration (a Sorbet `sig`) belongs to whoever declared the method with
  `def`, so the owner's `sig`s are not reported. A `define_method` body may
  be anyone's block, so its wrapper is not credited. A wrapper may replace
  itself from inside its own block when first called, as Sorbet's does.
  Wrappers installed any other way, e.g. by a plugin the owner merely
  requires or calling the wrapping library's helper, keep their location's
  source.
- A native method on a core class copied with `alias_method` or
  `define_method` is attributed to the copying source instead of
  `native-extension`.

Anything without such evidence is attributed by location, as before.
`Evaluation.capture_snapshot` starts recording only when first called.

## Global objects

Methods and mixins added directly to Ruby's global objects are checked too:
the top-level `main` object, `ENV`, `ARGF`, `ARGV`, `STDIN`, `STDOUT`, and
`STDERR`. Each is reported under that fixed label as its class, so
`def ENV.feature_flag` appears as `ENV.feature_flag` (`singleton_method`) and a
top-level `extend Helpers` as `main.singleton_class <- Helpers`
(`singleton_ancestor`). `$stdin`, `$stdout`, and `$stderr` are checked through
the `STD*` objects they normally refer to; a replacement stream assigned to
them is not.

## Removed methods

Methods can be taken away as well as added. A method plain Ruby defines on a
class (e.g. `String#squeeze` or `File.exist?`) that is missing after boot,
whether removed with `remove_method` or undefined with `undef_method`/`undef`,
is reported as `removed_instance_method` or `removed_singleton_method`.
So is an inherited method the class had in plain Ruby and newly undefines
(e.g. `class String; undef_method :tap; end`). Undefining a method the class
only gained during boot takes nothing away from plain Ruby and is not
reported: ActiveSupport, for instance, undefines its own `Object#with` on
`Integer`, `nil` and other immutable values.

Only classes plain Ruby defines and the global objects above are covered: for
other classes MonkeyControl has no record of their original methods. A removal
leaves no source location, so it is always attributed to `unknown` (approvals go
to `.monkey_control/allowed/unknown.yml`); the culprit has to be found by hand,
for example by searching dependencies for `remove_method`/`undef_method`.

## Source attribution

Every finding names the source key it is attributed to. These keys are public
data (the classes computing them are internal; see the [Ruby API](api.md)):

| Source key | Meaning |
| --- | --- |
| A gem name, e.g. `activesupport` | Code attributable to that gem's files |
| `application` | Code in the application, excluding nested dependency roots |
| `ruby-core` | Ruby's own code |
| `ruby-stdlib` | Code in Ruby's standard-library paths |
| `native-extension` | Native code without a more precise attributable source |
| `unknown` | Untraceable source, such as eval without a usable filename |

RubyGems/Bundler paths and Ruby source locations inform attribution. A clean
Ruby **subprocess** captures pristine Ruby methods and mixins for comparison.
Native methods have no Ruby source location: a new native method on a core
class can be reported as `native-extension`, not a guessed gem name.

## Identities

An approval's stable identity is **class + type + name + source key**. It is
not a dependency-version pin. Source locations are review context, not part of
that identity. Optional [`track_changes`](change-tracking.md) stores a separate
implementation fingerprint on an approval; without it, changed bodies remain
approved. Not every dependency upgrade produces a finding.

## Visibility changes

Visibility-only changes to methods of classes/modules present in pristine Ruby
are separate identities. This covers methods the class defines itself and
methods it inherits (`class String; private :frozen?; end` overrides Kernel's
public `frozen?` for String only), compared with the visibility plain Ruby
gives them. An inherited method plain Ruby lacks (one a gem added to `Object`)
is compared with the visibility the class inherits at scan time. The type
encodes both method kind and destination: `instance_method_visibility_public`,
`_protected`, or `_private`, and the corresponding
`singleton_method_visibility_*` types. The method name stays unchanged.
Approving a private method does not approve making it protected.
An added or redefined method is reported once, as a method patch, whose identity
(and approval) covers its visibility for as long as that definition remains. A
visibility change only becomes its own identity once the method is plain Ruby's
again.

These findings use `unknown` with no source location: reflection retains the
method body's location, not the caller of `public`, `private`, `protected`,
`module_function`, or `private_class_method`. MonkeyControl does not monkey-patch
Ruby or trace every boot-time call to guess that caller. Only the final state is
compared; temporary changes restored before scanning are invisible. Methods
inherited from anonymous modules and classes first loaded during application
boot have no visibility baseline. A same-name alias of an inherited method
(`alias_method :frozen?, :frozen?` in String) reflects exactly like a
visibility override, so it is treated as one: reported only if its visibility
differs. Existing method/mixin detection still applies to them.
