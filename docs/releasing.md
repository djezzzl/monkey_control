# Browser-based releases

The human maintainer authorizes every release. Agents may prepare and review
release **tooling**, but must not run either release workflow, bump the source
version, date a release, create tags, or publish without a separate explicit
human release request. Merging tooling is not that request.

Releases use [RubyGems Trusted Publishing](https://guides.rubygems.org/trusted-publishing/)
and the official `rubygems/release-gem` action. There is **no RubyGems API key,
GitHub PAT, or GitHub App secret** to store. The first release is still `0.1.0`;
this automation does not cut it until you request it.

## One-time setup (all in the browser)

1. Create/sign in to your [RubyGems account](https://rubygems.org/sign_up),
   verify its email, and enable MFA for UI and API access in account settings.
   Keep recovery codes safely. Find your **numeric account ID** (not your
   username) by opening `https://rubygems.org/api/v1/profiles/YOUR_HANDLE.json`
   and reading its `id` field.
2. Before the first push, create a
   [pending trusted publisher](https://rubygems.org/profile/oidc/pending_trusted_publishers)
   under that account with these exact values:

   | Field | Value |
   | --- | --- |
   | Gem name | `monkey_control` |
   | Repository owner | `djezzzl` |
   | Repository name | `monkey_control` |
   | Workflow filename | `release.yml` |
   | Environment | `release` |
   | Workflow repository owner/name | Leave blank (no external reusable publishing workflow) |

   Pending publishers let a never-published gem use OIDC on its **first** push;
   no manual bootstrap push is needed. After publication it becomes a normal
   publisher and the account becomes the gem owner. This does not reserve the
   gem name: confirm it is still available immediately before the first release.
   For an already-owned gem, add the same publisher from its Trusted publishers
   page instead.
3. In repository **Settings → Environments**, create `release`. Add yourself
   (`djezzzl`) as a **required reviewer**. Leave **Prevent self-review off** if
   you also dispatch the release: otherwise a sole maintainer cannot approve
   it. Disable administrator bypass where available. Under deployment branches
   and tags choose **Selected branches and tags**, and allow only the `master`
   **branch**, not all tags. The publisher must name this exact environment.
   The workflow also refuses to publish if no required reviewer is configured.
   Do not proceed if your repository/plan cannot enforce environment approvals.
4. In **Settings → Secrets and variables → Actions → Variables**, add repository
   variable **`RUBYGEMS_OWNER`** with that numeric RubyGems account ID. It is
   public account metadata, not a credential; the release action needs it for
   the pending publisher's first push.
5. In **Settings → Actions → General → Workflow permissions**, enable
   **Allow GitHub Actions to create and approve pull requests**. The workflows
   do not approve PRs; GitHub couples creation to this checkbox. The default
   token may stay read-only: each job requests only its needed permissions.
   Allow the pinned actions used by the workflows. Ensure any `v*` tag rules
   permit the release workflow's `GITHUB_TOKEN` to create the tag, without
   weakening normal `master` protections.
6. Merge the reviewed automation PR. Workflows with manual dispatch must exist
   on the default branch before their **Run workflow** buttons are available.

## Each release, from a phone

1. Open **Actions → Prepare release → Run workflow**, select `master`, and
   enter **`0.1.0` for the first release**. Later use `patch`, `minor`, `major`,
   or an explicit stable `x.y.z` greater than the current version. Prereleases
   are deliberately unsupported. Preparation opens/updates `release/x.y.z`
   as a PR: version and lockfile agree, Unreleased entries move into a dated
   UTC changelog section, and the first release switches README to RubyGems.
   No tag or gem is published.
2. Open the PR linked in the run summary. Review notes, version, date, and
   installation instructions; follow the repository's review cycle.
   **Whenever the source version changes**, open **Actions → Generate
   baselines → Run workflow**, select that **`release/x.y.z` branch** (not
   `master`), and set **commit_baselines: true**. Baselines and Rails provenance
   lockfiles record MonkeyControl's version, so even a version-only bump makes
   freshness checks stale. Wait for generation to commit, review its diff,
   then run **Actions → Ruby → Run workflow** on the updated release branch.
   The initial auto-dispatched CI may fail freshness until this refresh; the
   bot's baseline commit does not trigger PR CI automatically. The first
   `0.1.0` cut keeps the source version and needs no version-only refresh.
   See [baseline maintenance](baselines.md) for generation details.
   Wait for
   **Ruby CI on the PR's final head**, including all three supported Rubies and
   Ruby/Rails baseline checks, then merge manually. Do not merge on a green
   preparation run alone. PRs made with `GITHUB_TOKEN` do **not** trigger
   `pull_request` CI, so preparation explicitly dispatches **Ruby** on the
   PR branch. `workflow_dispatch` is GitHub's documented exception to token
   event suppression. No PAT is needed. If dispatch fails or the branch
   changes, use **Actions → Ruby → Run workflow** on that branch again.
3. Open **Actions → Release → Run workflow** on `master`, enter the exact
   prepared version, and leave **dry_run checked** for a rehearsal. It
   verifies source/lock/changelog agreement and released README instructions,
   nonempty release notes, empty
   Unreleased, valid dates, unused tag and RubyGems version, full test/lint
   matrix, baseline freshness, gem manifest and isolated installed-gem smoke
   checks. It cannot tag, publish, or create a GitHub Release. It does not
   exercise OIDC or prove that account/environment setup is correct.
4. Run **Release** again on `master` with that exact version and **uncheck
   dry_run**. After validation, open the pending deployment, review its
   commit and version, and tap **Review deployments → release → Approve
   and deploy**. Only this protected job gets `id-token: write` and
   `contents: write`. It rechecks availability, requires `master` to still
   match the tested commit, then the official action builds, tags `vX.Y.Z`,
   and publishes via short-lived OIDC credentials. The final step creates
   a GitHub Release with exactly that changelog section and attaches the gem.
5. Check the RubyGems version, owner, MFA metadata, tag target and GitHub
   release notes. The gem carries `rubygems_mfa_required: true`. Install the
   published version in a clean environment and repeat version/help and
   init/check smoke checks before announcing it.

Nothing publishes automatically on merge, push or tag. Preparation and release
each have a non-cancelling concurrency group; releases of different versions
cannot publish simultaneously. All direct actions in these two workflows are
pinned to immutable SHAs; review pin updates deliberately. Dependabot
([`.github/dependabot.yml`](../.github/dependabot.yml)) checks GitHub Actions
weekly and opens one grouped PR that updates the SHA pins and their `# vN`
comments; review the upstream changes before merging it.

## Failures and partial releases

Bad inputs, inconsistent files, an existing tag/version, a moved master,
failed checks, missing owner ID, or missing required reviewers stop the flow.
Do not override the guard or rerun blindly. If master moved while awaiting
approval, start a new run for the new head; prepare any new Unreleased work
first. A preparation retry may update its existing PR, so review the new head.

Publishing spans services and is **not atomic**. Bundler creates/pushes the tag
before pushing the gem. If the run fails, inspect the tag target, RubyGems and
GitHub Releases first. Never overwrite a published version or move a published
tag. If the gem exists but only GitHub Release creation failed, finish that
GitHub Release in the browser using the existing tag and changelog notes; do
not republish. If only a tag exists, the human must establish that no gem was
published and decide whether to remove that unused tag before retrying.
Agents must not perform either recovery action without explicit authorization.

## Local verification and manual fallback

Development checks (no release side effects):

```sh
bundle exec rake
bundle exec rake build
ruby script/smoke_gem.rb pkg/monkey_control-0.1.0.gem
ruby script/release.rb verify 0.1.0  # fails until a release is prepared
```

The smoke script checks package identity/version, Ruby/MFA metadata, and the
packaged executable, license, runtime/task code,
signatures, changelog and all shipped baselines; development files must be
absent. It installs into temporary `GEM_HOME`/`GEM_PATH`, supplies the minimal
app's boot prerequisite (`rake`), and runs version/help, `init --preset current`
and read-only `check`. It never uses a checkout/path dependency. Ruby/Rails
baseline CI additionally installs the packaged gem into fresh Rails apps and
checks `init --preset rails`/`check` across supported combinations.

If GitHub Actions is unavailable, the **human only** may use the manual path:
authorize and review the same release-file changes, confirm green final-head
CI and a clean checkout, run the checks above, verify tag/version availability
and ownership/MFA, configure temporary local RubyGems push credentials, then
run `bundle exec rake release`. This creates/pushes the tag and publishes.
Create the GitHub Release from the dated changelog section and verify the
published gem as above. Never commit credentials or run this fallback alongside
a pending automated release.
