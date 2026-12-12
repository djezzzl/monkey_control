# Source attribution

The public source model is `MonkeyControl::Source`, `SourceAttribution`, and
`Provenance`. Sources are identified as:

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
class can be reported as `native-extension`, not a guessed gem name. Ruby
reflection cannot reliably distinguish every C redefinition, particularly an
existing native method replaced by another native method.

An approval's stable identity is **class + type + name + source key**. It is
not a dependency-version pin. Source locations are review context, not part of
that identity. Optional [`track_changes`](change-tracking.md) stores a separate implementation
fingerprint on an approval; without it, changed bodies remain approved.
Not every dependency upgrade produces a finding.
