# Tracking approved implementations (opt-in)

By default an approval covers an identity (class + type + name + source key),
not its body. Change tracking also records each approved method's
implementation, so a changed body is reported for review.

## Enabling

Set `track_changes: true` in `.monkey_control.yml` to capture implementation
metadata on **newly approved methods**, through `review` or `init`.
`track_changes` and `strict_changes` must be YAML booleans, not strings or null.
Existing approvals without fingerprints remain valid and are **never** called
changed merely because tracking was enabled. Explicitly review them to establish
a baseline:

```sh
bundle exec monkey_control review --refresh-fingerprints --gem application
# After inspecting this source, an explicit batch refresh is also possible:
bundle exec monkey_control review --refresh-fingerprints --gem activesupport --batch allow
```

The refresh flag requires tracking to be enabled, includes existing method
approvals, and still requires an allow decision to save a fingerprint. Normal
review shows only unapproved/deferred identities and known changes.
`check` never writes or refreshes fingerprints.

## Fingerprints

Readable Ruby definitions are parsed with Prism and hashed using a versioned,
SHA-256 normalized AST (`prism-ast-v1`), using Prism >= 1.4. This format
explicitly fixes the **Ruby 3.3.0 grammar**, rather than following changing
Prism or Ruby defaults. Files rejected by that grammar have unavailable
coverage, including otherwise valid newer-Ruby syntax; they are never retried
using a moving `latest` grammar. The fingerprint tracks source, not changes to a
newer runtime's interpretation of unchanged source (for example, implicit `it`
parameters).

Ordinary comments, whitespace, source positions, and unrelated surrounding
definitions are excluded; literal types/values/encodings, identifiers,
parameters, and semantic operators/flags are retained. Semantic magic comments,
such as frozen-string and shareable-constant directives, can affect fingerprints.
AST-distinct parentheses such as `(value)` and `(value;)` remain distinct even
where they return the same value: their distinction can affect Ruby's `defined?`
semantics, and the fingerprint does not attempt to model every execution context.
The whole defining method or block is covered, not its enclosing file/class.
Aliases retain their original definition's location. Attribute-generated methods
(`attr`, `attr_reader`, `attr_writer`, `attr_accessor`) have unavailable
coverage: a source location cannot reliably distinguish their original
implementation from an alias to a different generated reader/writer.

Native methods use a `native-gem-v1` owning-gem-version proxy **only when the
source is already reliably attributed to a loaded gem**; this is not a native
body hash. A gem version change alone does not flag readable Ruby methods
whose normalized definitions are unchanged.

## Changed approvals

A known fingerprint difference reports **`status: changed`**, preserving the
original patch `type`, and warns by default. `strict_changes: true` makes these
findings fail only when global `strict` is enabled. `strict_todo` controls
deferred identities independently and never gates changed approvals.
Human/JSON reports and interactive review show previous/current fingerprints,
gem versions (when available), and locations. **Allow** replaces the approval
metadata without duplicating its identity; **todo** revokes its old approval
and records ordinary debt, so the deferral actually takes effect. Skip leaves
the old approval unchanged and the change will be reported next time.

## Stored metadata

Approval YAML remains schema **version 1**. Its optional `implementation`
mapping contains `fingerprint`, `version` (gem version or null), and `location`;
if coverage is unavailable it contains `unavailable` instead of `fingerprint`.
Malformed/unsupported metadata is rejected rather than silently trusted.
Disabling tracking restores identity-only checking without deleting metadata.

## Coverage limits

Unreadable/missing files, unparseable Ruby, eval/IRB pseudo-paths, ambiguous
source lines (including generators nested in a method on the same line),
attribute generators and their aliases, and unattributable native methods have
no fingerprint. Multiple observed implementations sharing one approval identity
(for example, shadowed methods in anonymous mixins) also have unavailable
coverage, not a fingerprint of an arbitrarily selected body; explicit refresh
cannot establish a single-body baseline for that identity. A tracking-enabled
scan explains these limitations on stderr, including for existing approvals.
They are not falsely reported as changed, do not independently fail the gate,
and Ruby source failures **never fall back to a gem-version-as-body
fingerprint**. Most native patches on core classes are only attributable to
`native-extension`, so cannot be version-fingerprinted.

Prism normalization is not behavioral equivalence: dynamic closures, runtime
values, called helpers, external files, and native binary rebuilds at the same
gem version are not covered. Eval supplying a real filename/line cannot always
be distinguished from file-backed code; files must match the loaded code.
Mixins, removals, and visibility-only findings remain identity-based.

## Rolling out

Roll out with warning-only tracking, explicitly refresh the approvals you can
inspect, then enable `strict_changes` once the recorded coverage is suitable.
