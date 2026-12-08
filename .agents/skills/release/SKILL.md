---
name: release
description: >-
  Determine the next version and cut, publish, monitor, or recover a Tokie
  release through the XcodeGen, SwiftPM, Sparkle, and GitHub Actions pipeline.
  Use when the user asks to cut a release, bump the version, draft release
  notes, tag and push a v* release, monitor or verify a GitHub Release and
  Sparkle appcast.xml, or re-run/recover a release workflow.
---

# Release Tokie

Cut and publish a signed, notarized release of Tokie. See `README.md`'s
"Auto-Updates & Releases" section and the pipeline reference files:
- CI workflow: `.github/workflows/release.yml` (runs on `macos-26`, builds universal `arm64 x86_64`)
- Packaging, signing & notarization: `scripts/sign_and_package.sh`
- Build number, release notes & appcast generator: `scripts/appcast.py`
- App metadata & Sparkle keys: `Apps/Tokie/Resources/Info.plist`, `project.yml`

Tokie's recent commits are plain imperative sentences with no `[scope]` prefix
and no consistent `feat:`/`fix:` conventional-commit convention (only a few
early MVP commits used prefixes). Do not invent or assume a commit-scope or
conventional-commit filter — inspect the full unfiltered commit history and
confirm the version bump with the user.

## Step 1: Verify prerequisites

1. Confirm GitHub CLI authentication works (`gh auth status`).
2. Confirm the repository has every secret required by
   `.github/workflows/release.yml`. Check names with `gh secret list` (never
   print secret values); if any required secret is missing, stop and tell the
   user which one:
   - Required: `APPLE_CERTIFICATE_P12_BASE64`, `APPLE_NOTARY_KEY_BASE64`,
     `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER_ID`, `SPARKLE_PRIVATE_KEY`
   - Optional: `APPLE_CERTIFICATE_PASSWORD` (only needed when the exported
     `.p12` has a passphrase)
3. Confirm a clean working tree (`git status --porcelain`). If dirty, stop and
   ask the user to commit or stash.
4. Confirm you are on `main` (`git branch --show-current`). If not, stop.
5. Fetch tags and fast-forward `main` before preparing the release:
   ```sh
   git fetch origin --tags && git pull --ff-only origin main
   ```
6. Verify bundle prerequisites enforced by `scripts/sign_and_package.sh`:
   - `Apps/Tokie/Resources/Info.plist` has non-empty `SUFeedURL` and
     `SUPublicEDKey`.
   - `com.apple.security.app-sandbox` is `<false/>` in both
     `Apps/Tokie/Resources/Tokie.entitlements` and
     `Apps/TokieHelper/Resources/TokieHelper.entitlements`.

## Step 2: Determine the next version

1. Find the latest `v*` tag using prerelease-aware version sorting (matching
   `.github/workflows/release.yml`):
   ```sh
   PREV_TAG="$(git -c versionsort.suffix=- tag -l 'v*' --sort=-v:refname | head -n 1)"
   echo "PREV_TAG=$PREV_TAG"
   ```
2. Read `CHANGELOG.md`. If its topmost versioned section (`## [X.Y.Z] ...` or
   `## [vX.Y.Z] ...`, skipping `## [Unreleased]`) is *not* yet tagged locally
   or on `origin`, that section's version **is** the next version — it was
   already drafted and just needs publishing. Verify the tag does not exist,
   compute `BUILD_NUMBER` (below), and skip straight to Step 3 with that
   version (skipping commit-based version prompting and changelog drafting).
3. Otherwise, collect commits since `$PREV_TAG`:
   ```sh
   git log "${PREV_TAG}..HEAD" --no-merges --pretty=format:'%s'
   ```
   (If `PREV_TAG` is empty, run `git log --no-merges --pretty=format:'%s'`.)
   If there are no commits since `$PREV_TAG`, stop:
   `"No commits since <PREV_TAG>. Nothing to release."`
4. Judge the version bump from what the commits actually changed:
   - New user-facing capability -> minor
   - Fixes / internal / docs only -> patch
   - Incompatible or breaking user-visible change -> ask explicitly
   - Prerelease (`vMAJOR.MINOR.PATCH-(alpha|beta|rc).N`) only if requested; note
     that any tag containing `-` (or `workflow_dispatch` with
     `prerelease=true`) is published as a GitHub prerelease and does **not**
     update `releases/latest/download/appcast.xml`.
   - `minor` and `patch` must be `< 1000` (enforced by `scripts/appcast.py`).
5. Always confirm the bump with the user (using the question tool if
   available, or directly in chat) instead of deciding silently, offering:
   - `Patch (X.Y.Z+1)`
   - `Minor (X.Y+1.0)`
   - `Major (X+1.0.0)`
   - `Custom`
6. Ensure `v<VERSION>` does not already exist locally or on `origin`:
   ```sh
   git rev-parse -q --verify "refs/tags/v<VERSION>" >/dev/null && echo "Tag exists locally"
   git ls-remote --tags origin "refs/tags/v<VERSION>"
   ```
7. Compute the strictly monotonic `CFBundleVersion` (`CURRENT_PROJECT_VERSION`):
   ```sh
   BUILD_NUMBER="$(python3 scripts/appcast.py build-number "<VERSION>")"
   echo "VERSION=<VERSION> BUILD_NUMBER=$BUILD_NUMBER"
   ```

## Step 3: Confirm the release

Before editing files or tagging (pushing `v*` publishes a signed/notarized
release and updates the Sparkle feed for users), show the user:
- Tag (`v<VERSION>`), version, `BUILD_NUMBER`, and prerelease status (`true`/`false`)
- The commit list since `$PREV_TAG` (or, if reusing an already-drafted
  `CHANGELOG.md` section, that section's entries)

Ask the user for explicit confirmation (using the question tool if available,
or directly in chat) with options:
- `Yes, release v<VERSION>`
- `Use a different version` (re-check tag uniqueness and recompute `BUILD_NUMBER`)
- `Cancel` (stop)

## Step 4: Update `CHANGELOG.md`

Skip drafting and editing if Step 2 found an already-drafted, untagged
`CHANGELOG.md` section for `<VERSION>` (still run the `appcast.py release-notes`
preview below to verify it parses).

`release.yml` + `scripts/appcast.py` resolve release notes in this precedence
order:
1. `workflow_dispatch` input `release_notes` (if non-empty)
2. Existing GitHub Release body for `v<VERSION>` (if non-empty)
3. Matching `## [<VERSION>]` (or `## [v<VERSION>]`) section in `CHANGELOG.md`
4. Fallback: bulleted commit subjects from `<PREV_TAG>..HEAD`

When drafting or updating `CHANGELOG.md`:
1. Check whether `CHANGELOG.md` has an `## [Unreleased]` section with content.
2. If `## [Unreleased]` is empty or missing, draft entries from the commits
   gathered in Step 2:
   - **Rewrite each entry user-facing.** Do not echo commit subjects verbatim —
     describe what changed from the user's perspective.
     - Bad: `"Replace menu bar popover with native NSMenu"`
     - Good: `"Replaced the menu bar popover with a native macOS menu showing tracking status, today's total, and quick pause/resume options."`
   - Drop entries with no user-visible impact (internal refactors, CI/build
     plumbing, skill/doc-only changes).
   - Keep entries succinct — one line each, no technical jargon.
   - Follow `scripts/appcast.py` (`markdown_to_html`) constraints: supports
     `#`–`####` headings, flat `-`/`*`/`+` or `1.` lists, paragraphs,
     `` `code` ``, `[text](https://...)` links, `**bold**`/`__bold__`, and
     `*italic*`. Avoid fenced code blocks, Markdown tables, and nested lists.
   - Confirm the drafted entries with the user (using the question tool if
     available, or directly in chat) before writing `CHANGELOG.md`.
3. Rename `## [Unreleased]` to `## [<VERSION>] - YYYY-MM-DD` (today's date) and
   add a new empty `## [Unreleased]` above it (creating `CHANGELOG.md` or adding
   `## [Unreleased]` at the top if not yet present).
4. Preview the exact notes `appcast.py` resolves and confirm it extracts the
   new `CHANGELOG.md` section rather than falling back to raw git commits:
   ```sh
   python3 scripts/appcast.py release-notes \
     --version "<VERSION>" \
     --changelog CHANGELOG.md \
     --prev-tag "$PREV_TAG"
   ```

## Step 5: Update version strings, validate locally, commit & push `main`

1. Edit `project.yml` under `settings.base` (skip editing if both already match
   `<VERSION>` and `<BUILD_NUMBER>` and are already committed):
   - `MARKETING_VERSION: "<VERSION>"`
   - `CURRENT_PROJECT_VERSION: "<BUILD_NUMBER>"`
   (`Tokie.xcodeproj` is gitignored; `release.yml` also passes both values on
   the `xcodebuild` command line.)
2. Run all tests and a Release build before committing, pushing, or tagging:
   ```sh
   swift test --package-path Packages/TokieCore
   swift test --package-path Packages/TokieTracking
   python3 -m unittest discover -s scripts -p 'test_*.py' -v
   xcodegen generate
   xcodebuild \
     -project Tokie.xcodeproj \
     -scheme Tokie \
     -configuration Release \
     -derivedDataPath build/DerivedData \
     CODE_SIGNING_ALLOWED=NO \
     build
   ```
   Note: CI runs on `macos-26` with `ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO`.
   Do not rely on unguarded macOS 27+ SDK APIs.
3. Commit and push `main` before creating the tag (skip the commit if
   `CHANGELOG.md` and `project.yml` were already committed, while still ensuring
   `main` is pushed to `origin`):
   ```sh
   git add CHANGELOG.md project.yml
   git commit -m "Release v<VERSION>"
   git push origin main
   ```

## Step 6: Tag, push & monitor GitHub Actions

1. Create an annotated tag and push it:
   ```sh
   git tag -a "v<VERSION>" -m "Release v<VERSION>"
   git push origin "v<VERSION>"
   ```
   Pushing `v*` triggers `.github/workflows/release.yml` on `macos-26`, which
   runs: secret/metadata validation -> SwiftPM & Python tests -> `xcodegen` ->
   universal (`arm64 x86_64`) Release build -> DMG/ZIP signing, notarization &
   stapling (`scripts/sign_and_package.sh`) -> Sparkle EdDSA signing &
   cumulative `appcast.xml` (`scripts/appcast.py`) -> GitHub Release with
   `SHA256SUMS.txt`.
2. Find the workflow run whose `headSha` matches the tagged commit (using
   `git rev-list -n 1`, since annotated tags have a tag object SHA distinct from
   the commit SHA) and watch it to completion:
   ```sh
   TAG_SHA="$(git rev-list -n 1 "v<VERSION>")"
   echo "TAG_SHA=$TAG_SHA"
   gh run list --workflow release.yml --event push --limit 5 \
     --json databaseId,headSha,status,conclusion,url
   gh run watch <RUN_ID> --exit-status
   ```
   On failure, inspect the failed logs (`gh run view <RUN_ID> --log-failed`),
   report the root cause, and stop. Do **not** retry automatically.

## Step 7: Verify published release & report

1. Verify the published GitHub Release is non-draft, has the expected
   prerelease flag, and includes all 4 assets (`Tokie-<VERSION>.dmg`,
   `Tokie-<VERSION>.zip`, `appcast.xml`, `SHA256SUMS.txt`):
   ```sh
   gh release view "v<VERSION>"
   ```
2. For stable releases, verify the live Sparkle feed returns HTTP 200 and
   lists the new `<sparkle:shortVersionString>` and `<sparkle:version>`:
   ```sh
   curl -fsSL https://github.com/limboy/tokie/releases/latest/download/appcast.xml | head -n 40
   ```
3. Confirm all commits are pushed (`git status --short --branch`) and report to
   the user:
   - Version and `BUILD_NUMBER` released (and prerelease status if applicable)
   - Link: `https://github.com/limboy/tokie/releases/tag/v<VERSION>`
   - For stable releases: existing installs will pick this up via Sparkle's
     automatic check (or immediately via `Tokie › Check for Updates…`,
     `Settings › Updates`, or the menu bar menu), since `SUFeedURL` points at
     `releases/latest/download/appcast.xml`.

## Recovery & Important Rules

- **Manual `workflow_dispatch` recovery** (e.g., to rebuild an existing tag
  after fixing an external/secret issue or to override release notes):
  ```sh
  gh workflow run release.yml \
    -f tag="v<VERSION>" \
    -f release_notes="..." \
    -f prerelease=false
  ```
- **Always confirm the version and drafted changelog entries** before writing,
  committing, or tagging.
- **Never tag a release** if the working tree is dirty, you are not on `main`,
  or `main` has not been pushed.
- **Never skip the changelog update** — `scripts/appcast.py` silently falls back
  to raw commit subjects if the version section is missing, shipping raw git
  logs to Sparkle users.
- **Do not invent a commit-scope or conventional-commit filter** (`[mac]`,
  `feat:`, `fix:`, etc.) — inspect the full unfiltered history and confirm the
  version bump with the user.
- **If the GitHub Actions run fails, do not blindly retry.** Diagnose and report
  the root cause first, and only retry after fixing it.
- **Tag immutability**: Never delete or force-move a `v*` tag after it has
  been published to Sparkle users; cut a new patch version
  (`vMAJOR.MINOR.(PATCH+1)`) instead.
- **Canonical publishing path**: Tag-triggered `.github/workflows/release.yml`
  is the canonical publisher; do not manually publish a locally signed DMG/ZIP
  under the same version after pushing a tag.
