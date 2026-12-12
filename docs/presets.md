# Presets and curated baselines

Presets choose the initial approvals `init` records; see
[getting started](getting-started.md) for the first-run workflow.

## Presets

| Preset | Initial approvals | When to choose it | Availability |
| --- | --- | --- | --- |
| `none` | Nothing; every finding needs review | Review the entire existing state yourself | Free |
| `current` | All currently observed patch identities, except existing todo debt | Explicitly trust your existing state and gate future additions | Free |
| `core` | Observed identities matching the bundled Ruby-library baseline | Start with free curated Ruby-library approvals and review the rest | Free; matching runtime baseline required |
| `rails` | Observed identities matching a curated Rails baseline | Start with curated Rails approvals and review application-specific differences | **MonkeyControl Pro (paid)**; matching baseline required |

`current` is an explicit acceptance of what is loaded now, **not a curated safety
judgment**. Curated presets approve only the observed intersection with a
baseline; unused entries are never copied. MonkeyControl Pro provides paid
curated Rails baselines; the MIT-licensed free gem ships only core baselines.
Without a compatible Pro baseline loaded, `--preset rails` exits with status 2
and free alternatives, never a fallback.

## Curated baselines

The free gem ships **core** baselines for Ruby **3.3**, **3.4**, and **4.0**,
generated on Ruby **3.3.14**, **3.4.13**, and **4.0.10**. They cover Ruby's own
libraries loaded by the tool, not arbitrary gems. Curated **Rails baselines belong to MonkeyControl Pro (paid)** and are
not bundled in the free gem. Free Rails boot, scanning, checking, reviewing, and
your own explicit approvals remain available.

Selection prefers the closest compatible earlier-or-equal minor within the
same major (for both Ruby and Rails). Without a matching baseline, initialization
fails; there is **no silent fallback**. Explicitly choose
`init --preset current` if accepting the existing state is appropriate, or
`init --preset none` to review everything yourself.
Different dependency patch versions or application settings may still need review.

Curated baselines intentionally contain no application approvals. For example,
Rails' application-specific `ApplicationHelper` mixed into
`ApplicationController::HelperMethods` requires review.

Presets seed approvals **only during init**. Existing projects keep working:
`check` and `review` use stored approvals and todo debt, not preset baselines.
A previously initialized project with `preset: rails` does not need Pro to keep
checking or reviewing. Reinitializing with `--force` requires a fresh explicit
choice.

See [baseline generation and maintenance](baselines.md) for the installed
`monkey_control:generate_baseline` Rake task and the user-dispatched
**Generate baselines** workflow, which generates only free core baselines.
It uploads artifacts and can optionally commit the results to the selected
branch; it does not release, tag, or merge.
