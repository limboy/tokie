---
name: release
description: >-
  Releases a new version of Tokie through the XcodeGen, SwiftPM, Sparkle, and
  GitHub Actions pipeline. Use when the user asks to cut a release, bump the
  version, draft release notes, tag and push a v* release, monitor or verify a
  GitHub Release and Sparkle appcast.xml, or re-run/recover a release workflow.
---

# Tokie Release Runbook

Release pipeline reference files:
- CI workflow: `.github/workflows/release.yml` (runs on `macos-26`, builds universal `arm64 x86_64`)
- Packaging, signing & notarization: `scripts/sign_and_package.sh`
- Build number, release notes & appcast generator: `scripts/appcast.py`
- App metadata & Sparkle keys: `Apps/Tokie/Resources/Info.plist`, `project.yml`

## 1. Pre-flight Checks

1. Confirm a clean working tree on `main` synced with `origin/main`:
   ```sh
   git status --short --branch
   git fetch origin --tags
   ```
2. Find the previous `v*` tag and inspect commits since then:
   ```sh
   PREV_TAG="$(git -c versionsort.suffix=- tag -l 'v*' --sort=-v:refname | head -n 1)"
   echo "PREV_TAG=$PREV_TAG"
   git log "${PREV_TAG}..HEAD" --no-merges --oneline
   ```
3. Verify bundle prerequisites remain intact:
   - `Apps/Tokie/Resources/Info.plist` has non-empty `SUFeedURL` and `SUPublicEDKey`.
   - `com.apple.security.app-sandbox` is `<false/>` in both `Apps/Tokie/Resources/Tokie.entitlements` and `Apps/TokieHelper/Resources/TokieHelper.entitlements`.

## 2. Version & Build Number

1. Choose a SemVer tag `vMAJOR.MINOR.PATCH` (or prerelease `vMAJOR.MINOR.PATCH-(alpha|beta|rc).N`).
   - Any tag containing `-` (or `workflow_dispatch` with `prerelease=true`) is published as a GitHub prerelease and does **not** update `releases/latest/download/appcast.xml`.
   - `minor` and `patch` must be `< 1000`.
2. Ensure the tag does not already exist locally or on `origin`:
   ```sh
   git rev-parse -q --verify "refs/tags/v<VERSION>" >/dev/null && echo "Tag exists locally"
   git ls-remote --tags origin "refs/tags/v<VERSION>"
   ```
3. Compute the strictly monotonic `CFBundleVersion` (`CURRENT_PROJECT_VERSION`):
   ```sh
   BUILD_NUMBER="$(python3 scripts/appcast.py build-number "<VERSION>")"
   echo "VERSION=<VERSION> BUILD_NUMBER=$BUILD_NUMBER"
   ```

## 3. Prepare Release Notes & Version Bump

`release.yml` + `scripts/appcast.py` resolve release notes in this precedence order:
1. `workflow_dispatch` input `release_notes` (if non-empty)
2. Existing GitHub Release body for `v<VERSION>` (if non-empty)
3. Matching `## [<VERSION>]` (or `## [v<VERSION>]`) section in `CHANGELOG.md`
4. Fallback: bulleted commit subjects from `<PREV_TAG>..HEAD`

`scripts/appcast.py` (`markdown_to_html`) supports `#`–`####` headings, flat `-`/`*`/`+` or `1.` lists, paragraphs, `` `code` ``, `[text](https://...)` links, `**bold**`/`__bold__`, and `*italic*`. Avoid fenced code blocks, Markdown tables, and nested lists in `CHANGELOG.md` release sections.

1. Add `## [<VERSION>] - YYYY-MM-DD` at the top of `CHANGELOG.md` (create `CHANGELOG.md` if missing) with concise user-facing changes.
2. Update `project.yml` (`Tokie.xcodeproj` is gitignored; `release.yml` also passes both values on the `xcodebuild` command line):
   - `MARKETING_VERSION: "<VERSION>"`
   - `CURRENT_PROJECT_VERSION: "<BUILD_NUMBER>"`
3. Preview the exact notes `appcast.py` will embed:
   ```sh
   python3 scripts/appcast.py release-notes \
     --version "<VERSION>" \
     --changelog CHANGELOG.md \
     --prev-tag "$PREV_TAG"
   ```

## 4. Local Validation

Run all tests and a Release build before committing or tagging:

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

Note: CI runs on `macos-26` with `ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO`. Do not rely on unguarded macOS 27+ SDK APIs.

## 5. Confirm, Commit, Tag & Push

Stop and present a concise summary to the user before creating or pushing the tag (pushing `v*` publishes a signed/notarized release and updates the Sparkle feed for users):
- Tag (`v<VERSION>`), version, `BUILD_NUMBER`, and prerelease status (`true`/`false`)
- Commits included since `$PREV_TAG`
- Resolved release notes preview

Only after explicit user confirmation:

```sh
git add CHANGELOG.md project.yml
git commit -m "Release v<VERSION>"
git tag -a "v<VERSION>" -m "Release v<VERSION>"
git push origin main
git push origin "v<VERSION>"
```

## 6. Monitor CI & Verify Published Release

1. Watch the triggered `release.yml` run:
   ```sh
   gh run list --workflow release.yml --limit 5
   gh run watch <RUN_ID>
   ```
   If it fails, inspect logs with:
   ```sh
   gh run view <RUN_ID> --log-failed
   ```
2. Verify the published GitHub Release is non-draft, has the expected prerelease flag, and includes all 4 assets (`Tokie-<VERSION>.dmg`, `Tokie-<VERSION>.zip`, `appcast.xml`, `SHA256SUMS.txt`):
   ```sh
   gh release view "v<VERSION>"
   ```
3. For stable releases, verify the live Sparkle feed returns HTTP 200 and lists the new `<sparkle:shortVersionString>` and `<sparkle:version>`:
   ```sh
   curl -fsSL https://github.com/limboy/tokie/releases/latest/download/appcast.xml | head -n 40
   ```

## 7. Re-running & Guardrails

- **Manual workflow dispatch** (e.g., to rebuild an existing tag or override notes):
  ```sh
  gh workflow run release.yml \
    -f tag="v<VERSION>" \
    -f release_notes="..." \
    -f prerelease=false
  ```
- **Tag immutability**: Never delete or force-move a `v*` tag after it has been published to Sparkle users; cut a new patch version (`vMAJOR.MINOR.(PATCH+1)`) instead.
- **Required GitHub Actions secrets** validated by `release.yml`:
  `APPLE_CERTIFICATE_P12_BASE64`, `APPLE_CERTIFICATE_PASSWORD` (if the `.p12` has a passphrase), `APPLE_NOTARY_KEY_BASE64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER_ID`, and `SPARKLE_PRIVATE_KEY`.
