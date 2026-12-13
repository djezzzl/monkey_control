# Releasing

The human maintainer authorizes releases. Everything can be done in a browser,
including on a phone: dispatch **Prepare release**, review its draft PR, mark it
ready, wait for green CI and merge. Merging a prepared release to `master`
authorizes **Release** to tag and publish, subject to the `release` environment's
approval rules. An automation change alone does not cut or publish a release.

## One-time browser setup

1. Create or sign into the intended [RubyGems account](https://rubygems.org/sign_up).
   Enable [multi-factor authentication](https://guides.rubygems.org/setting-up-multifactor-authentication/)
   for UI and API operations and securely retain recovery codes. The gem declares
   `rubygems_mfa_required: true`; Trusted Publishing does not require an OTP or
   a long-lived API key in Actions secrets.
2. For the first release, create a
   [pending trusted publisher](https://rubygems.org/profile/oidc/pending_trusted_publishers):
   gem **monkey_control**, repository owner **djezzzl**, repository name
   **monkey_control**, workflow filename **release.yml**, environment **release**.
   Leave the optional workflow-repository fields blank: the publishing job is
   in this repository, not an external reusable workflow. A pending publisher
   does not reserve the gem name; verify it is still available before releasing.
   For an already owned gem, add the same publisher under the gem's **Trusted
   publishers** page instead. See [RubyGems' guide](https://guides.rubygems.org/trusted-publishing/).
3. Find your RubyGems **numeric account ID** using your public profile/API
   (`https://rubygems.org/api/v1/profiles/YOUR_HANDLE.json`, field `id`).
   In GitHub **Settings → Secrets and variables → Actions → Variables**, create
   repository variable **RUBYGEMS_OWNER_ID** with that ID. It is not a secret.
   The publishing action needs it to turn a pending publisher into ownership
   on the first push; retain it for subsequent releases.
4. In GitHub **Settings → Environments**, create **release**. Limit deployment
   branches to **master**. Optionally add required reviewers, disable approval
   bypass, and decide whether to prevent self-review (then another authorized
   person must approve). Environment review availability depends on GitHub's
   plan/repository visibility. Review the workflow changes and branch rules
   protecting `master`; do not grant Actions a blanket bypass.
5. In **Settings → Actions → General → Workflow permissions**, enable
   **Allow GitHub Actions to create and approve pull requests**. The workflow
   only creates PRs, never approves or merges them. Jobs request their own
   minimal write permissions; the default can remain read-only. Ensure repository
   or organization action policies permit `actions/checkout`, `ruby/setup-ruby`,
   and the SHA-pinned `rubygems/release-gem` action.
6. Protect `master` with required PR reviews and CI checks. Permit the Actions
   token to create **release/vX.Y.Z** branches and **vX.Y.Z** tags; if rulesets
   prohibit tag creation by that token, adjust the narrowly scoped release-tag
   rule before releasing, not the protection on `master`. No PAT, GitHub App
   private key, or RubyGems API key is needed.

## Each release from a phone

1. Open **Actions → Prepare release → Run workflow**, choose **master**, enter
   a stable version such as **0.2.0**, and run. For the first **0.1.0**, enter
   **current** (or **0.1.0**): the source version is already correct. No automatic
   patch/minor/major guess is made; choose the version against the
   [API compatibility promise](api.md#compatibility).
2. Open the draft PR linked in the run summary. Preparation updates
   `lib/monkey_control/version.rb`, moves `[Unreleased]` notes into a dated
   `## [X.Y.Z] - YYYY-MM-DD` section while retaining an empty `[Unreleased]`,
   and switches the first release's README to `gem "monkey_control"`.
   Review the notes, especially [known detection limits](known-limits.md).
   Edit mistakes in the PR using GitHub's editor.
3. Tap **Ready for review**. This human event starts CI. PR creation by
   `GITHUB_TOKEN` deliberately does not trigger other workflows, so leaving
   the PR draft is not sufficient. Request Copilot and an independent review
   following [AGENTS.md](../AGENTS.md), address findings, and wait for final-head
   CI: Ruby 3.3/3.4/4.0 tests + Standard, and Ruby/Rails baseline freshness.
4. Merge the PR yourself. **Release** automatically runs on the merge commit,
   repeats that matrix and baseline verification, builds and checks the gem
   manifest, and installs the packaged gem in a fresh gem environment to test
   version/help and a minimal Bundler application's `init --preset current`
   followed by `check`.
5. If environment approval is enabled, open the run and approve **release**.
   The job verifies source/changelog/package versions, checks RubyGems and the
   tag, creates `vX.Y.Z` at that exact tested commit, exchanges GitHub OIDC for
   short-lived RubyGems credentials, publishes, and creates a GitHub Release
   from that version's changelog notes. It never merges a PR.
6. Verify the new version on [RubyGems](https://rubygems.org/gems/monkey_control)
   and [GitHub Releases](https://github.com/djezzzl/monkey_control/releases):
   ownership, metadata, version, tag target and notes must agree. Check the
   smoke-test output in Actions. For stronger post-publish assurance, install
   the **published** version in a fresh application and repeat version/help
   and init/check; this can use a browser-hosted development environment.

## Safety and retry behavior

Only a newly dated section for the current source version triggers publication
on push. Ordinary `[Unreleased]` edits do not publish the previous version.
Both workflows reject non-`master` execution; release runs are serialized and
do not cancel an in-flight push. There is no tag-push trigger, so the generated
tag cannot recursively release.

Preparation rejects malformed, older, already noted, or empty releases before
writing. Re-running preparation on the same unmerged version links the existing
PR instead of force-pushing or duplicating it. An orphan release branch is an
explicit error: inspect it in the browser and remove it only if safe, then retry.
If the notes or version need changing, edit the PR rather than regenerating it.

Re-run a failed **Release** run's jobs on its **original commit**. Alternatively,
dispatch **Release** from **master** to retry its current dated version (not an
older version after master has advanced). A tag targeting another commit always
fails; tags are never moved or overwritten. If the version already exists on
RubyGems, publication is skipped **only** with the exact matching source tag;
the run may then create missing GitHub notes. Existing GitHub releases are
preserved. The workflow cannot prove registry ownership from a name alone and
does not republish or yank anything. Registry/network errors fail closed.

The tag is created before the publishing action. If publishing fails afterward,
it can be retried against that same tagged commit. Because releases are not an
atomic transaction across GitHub and RubyGems, inspect both services before
retrying. Never delete a published version or move a public tag to "repair" it;
prepare a new version for fixes.

## Local validation and remaining live checks

Maintainers developing automation can run:

```sh
bundle exec rake
bundle exec rake build
ruby script/release_tools.rb package
actionlint
```

`script/release_tools.rb` is maintenance-only and excluded from the gem. Its
preparation/parsing/retry decisions have focused tests. Never run its `prepare`
command on the real release branch just to test it: it writes release files.
Use a disposable copy for a dry run. Do not run `rake release`, create a tag,
or dispatch publication as part of validating an automation PR.

Packaging checks require the executable, license, task code, changelog and all
shipped Ruby/Rails baselines, and reject development files. The source remains
MIT free core; no Pro feature or dependency is involved. Action lint and local
tests cannot verify pending-publisher conversion, real OIDC exchange, account
ownership, environment approvals, ruleset permissions, registry propagation or
GitHub Release creation. Confirm these on the first human-authorized real run.
