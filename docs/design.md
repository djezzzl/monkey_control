# Design rationale

Why MonkeyControl decides what a patch is the way it does. For what is
reported, see [what is detected](detection.md). A proposed replacement,
judging patches by what Ruby dispatches to, is under review in
[behavior model](behavior-model.md).

## A patch is a change by someone else

A method or mixin is a patch only when its source differs from the source that
owns its class. A gem spreading one class over many files, or an application
reopening its own classes, is ordinary code organization, not a patch. A source
writing into a class it does not own is, including the application adding
`Array#sum_squares`. Two exceptions: application-owned classes are the
application's business and are not checked at all, so a gem generating methods
on your model is not a patch; and mixing one of Ruby's own modules (such as
`Comparable`) into any class is not a patch.

Ownership is decided once per class:

- A class plain Ruby already defines is owned by whoever wrote most of its
  plain-Ruby methods, with Ruby winning ties. `Array` and `Kernel` are owned by
  Ruby itself, while RubyGems' `Gem` is owned by `ruby-stdlib`, so its lazily
  loaded files are not patches of it.
- Any other class is owned by the source of the file that first defined its
  constant. Constants created in C report no file, so ownership falls back to
  the enclosing namespace (`JSON::Ext::Generator` belongs to `JSON`), then to
  the dominant source of the class's methods, then to `native-extension`.

Native methods have no source location, and native code cannot say which
library compiled it. A new native method on a class Ruby itself owns is
reported as `native-extension` rather than a guessed gem; on any other class it
is attributed to the class owner.

## Comparing with a pristine Ruby process

By the time the scan runs, the application process already contains every
patch, so it cannot tell what Ruby originally looked like. MonkeyControl runs
the scanner in a separate, clean `ruby` subprocess of the same interpreter,
without the parent's Bundler setup. Whatever exists there (classes, methods
with their locations, mixins, visibilities) is Ruby's natural state for exactly
the Ruby in use: such code is attributed to the class owner even when it lives
in a Ruby file, such as RubyGems' `Kernel#require`. The same snapshot is what
makes removed methods and visibility changes detectable.

## Approvals record deviations only

Approval files list only what departs from a class's natural state, never the
methods a class has from plain Ruby or from its own source. Approvals are split
into one file per source key (`.monkey_control/allowed/<source-key>.yml`), so
reviewing a dependency upgrade usually touches one file.

An approval's identity is **class + type + name + source key**. Source
locations and dependency versions are deliberately left out: moving code or
upgrading a gem that keeps the same patches does not invalidate reviewed
decisions. Tracking body changes is a separate, opt-in concern; see
[change tracking](change-tracking.md).

Presets only seed approvals during `init`. The `ruby` preset covers stock Ruby
and reviewed standard libraries; `rails` uses a Rails baseline. After init,
`check` and `review` use stored decisions and never seed approvals from presets.
They may inspect a compatible baseline to classify legacy approval origins for
[unused-decision maintenance](stale-decisions.md).

## Report, never guess

When provenance cannot be established, MonkeyControl reports `unknown` or
unavailable rather than inventing attribution, fingerprints, or fallbacks. An
`unknown` source is never treated as the class owner, so outside
application-owned classes its changes are always findings; like any finding,
they can still be approved (under `unknown`) or excluded. Stored decisions that cannot be interpreted are rejected rather than
trusted.

## Free core and Pro

The open-source core detects, attributes, and gates patches, and ships curated
Ruby and Rails baselines so it works on Rails out of the box. Further curation
and team workflow belong to the separate MonkeyControl Pro. The core never
silently depends on Pro: a preset without its baseline fails with guidance
rather than falling back.
