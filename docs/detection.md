# What is detected

MonkeyControl inspects the **loaded runtime**, not source text. It checks
instance and singleton methods, named mixins (including singleton-class mixins),
and methods in anonymous included/prepended modules, even shadowed anonymous
definitions. It compares each method or mixin's source with the class owner's
source. Application-owned classes are ignored: a gem generating methods on
your own model is not a patch to someone else's class. Application code reopening
`Array`, however, is reported. There are no broad Rails namespace exemptions.

Methods and mixins added directly to Ruby's global objects are checked too:
the top-level `main` object, `ENV`, `ARGF`, `ARGV`, `STDIN`, `STDOUT`, and
`STDERR`. Each is reported under that fixed label as its class, so
`def ENV.feature_flag` appears as `ENV.feature_flag` (`singleton_method`) and a
top-level `extend Helpers` as `main.singleton_class <- Helpers`
(`singleton_ancestor`). `$stdin`, `$stdout`, and `$stderr` are checked through
the `STD*` objects they normally refer to; a replacement stream assigned to
them is not. MonkeyControl reopens `STDOUT` to keep boot output out of the
report, and `IO#reopen` discards singleton methods, so methods defined on
`STDOUT` before the application boots (e.g. by a `RUBYOPT=-r` preload) are not
seen.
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
other classes MonkeyControl has no record of their original methods. A removal leaves no source location,
so it is always attributed to `unknown` (approvals go to
`.monkey_control/allowed/unknown.yml`); the culprit has to be found by hand,
for example by searching dependencies for `remove_method`/`undef_method`.

## Visibility changes

Visibility-only changes to methods of classes/modules present in pristine Ruby
are separate identities. This covers methods the class defines itself and
methods it inherits (`class String; private :frozen?; end` overrides Kernel's
public `frozen?` for String only), compared with the visibility plain Ruby
gives them. An inherited method plain Ruby lacks (one a gem added to `Object`)
is compared with the visibility the class inherits at scan time. The type encodes both method kind and destination:
`instance_method_visibility_public`, `_protected`, or `_private`, and the
corresponding `singleton_method_visibility_*` types. The method name
stays unchanged. Approving a private method does not approve making it protected.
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
differs.
Existing method/mixin detection still applies to them.
As with other runtime reflection, changing methods MonkeyControl or its
dependencies themselves need can prevent the scan from completing.

See [source attribution](source-attribution.md) for how findings are
attributed and identified.
