# Release and Notarization

OriginLens ships outside the Mac App Store as a DMG. There are two ways to sign it, and the scripts support both:

| Mode | Flag | Cost | Result |
| --- | --- | --- | --- |
| **Ad-hoc** (what this repository uses) | `--adhoc` | free | The app is signed with an ad-hoc signature. Apple never sees it, so it cannot be notarized: macOS blocks it on first launch until the user allows it in System Settings › Privacy & Security. The DMG is left unsigned so that it opens without a second block. |
| **Developer ID** | default | Apple Developer Program, 99 USD/year | Signed and notarized. Opens with a double click and no warning. |

`scripts/release/release.defaults.env` (tracked) sets `RELEASE_SIGNING="adhoc"`, so every script defaults to the free
path. Switch by setting `RELEASE_SIGNING="developer-id"` (in the environment or the git-ignored `release.env`) or by
passing `--developer-id`.

## Public beta policy

- Releases are labelled **public beta** while they are ad-hoc signed, not notarized, and tested on a limited range of Macs.
- The site, disk image and release notes describe the first-launch Open Anyway step, that macOS may ask again after an
  update, and that Full Disk Access may need to be granted again.
- OriginLens targets macOS 14 Sonoma or later on Apple silicon and Intel. Release checks ran on macOS 27 with Apple silicon. The 0.4.6 to 0.4.7 migration also passed in a macOS Sonoma 14.8.7 virtual machine on Apple silicon. Intel Macs and other macOS versions remain unverified.
- The deployment target remains macOS 14.0 so the app can be tested on the declared minimum when a suitable machine
  is available.
- M3, M4 and M6 in `docs/qa/QA-<version>.md` are release blockers: the real move to Trash, Put Back without Full Disk
  Access, and failed and skipped items must pass on a real Mac with the Release artifact. A release that changes app
  identity must also pass M2, the migration check. UI tests on invented data do not replace these checks.

While the app is ad-hoc signed with limited platform coverage, every public page and note calls it a
**beta**, and tells people that macOS asks for **Open Anyway** again after each update (an administrator may have to
confirm) and that Full Disk Access may have to be granted again.

## One-time setup — ad-hoc (free)

Nothing to buy, install or configure. The bundle identifier, the signing mode and the public URLs are tracked in
`scripts/release/release.defaults.env` (and in `Config/OriginLens.xcconfig` for Xcode), so a fresh clone releases the
same app. `release.env` is optional; its `DEVELOPER_ID_APPLICATION` and `NOTARY_KEYCHAIN_PROFILE` entries are ignored
while `RELEASE_SIGNING="adhoc"`. The first packaging installs `dmgbuild` (pinned, hash-checked) from PyPI into
`build/tools`, which needs Python 3.10 or later and a network connection once.

```bash
scripts/release/release.sh --adhoc
```

What this build cannot do: it is **not notarized**, and no document, release note or landing page may say it is.
Everyone who downloads it sees a Gatekeeper refusal the first time — see "Publishing" for the wording to give them.

## One-time setup — Developer ID (paid)

1. **Apple Developer Program membership** (needed for Developer ID certificates and notarization). A free Apple ID
   issues only "Apple Development" certificates, which cannot be notarized and which other Macs refuse to run.
2. **Developer ID Application certificate** in the login keychain. Check with:
   ```bash
   security find-identity -v -p codesigning
   ```
3. **Bundle identifier** registered for the app when using Developer ID (Certificates, Identifiers & Profiles).
4. **Notarization credentials** stored in the keychain (an app-specific password or an App Store Connect API key):
   ```bash
   xcrun notarytool store-credentials "originlens-notary" --apple-id "you@example.com" --team-id "ABCDE12345"
   ```
5. **Local configuration** (git-ignored):
   ```bash
   cp scripts/release/release.env.example scripts/release/release.env
   ```
   Fill in `ORIGINLENS_TEAM_ID`, `DEVELOPER_ID_APPLICATION` and `NOTARY_KEYCHAIN_PROFILE`; the bundle identifier and
   the public URLs are already tracked. Optionally put the team in `Config/OriginLens.local.xcconfig` so Xcode
   archives from the IDE use it too.

Never commit certificates, `.p12`/`.cer` exports, passwords, API keys (`AuthKey_*.p8`) or `release.env`.

## Versioning

- `MARKETING_VERSION` (user-facing, semantic: `0.4.4`) and `CURRENT_PROJECT_VERSION` (monotonic build number) live in
  `Config/OriginLens.xcconfig`. Bump both for every public build.
- Write what changed in `CHANGELOG.md` under a `## <version>` heading **before** building: `release-notes.sh` copies that
  section into the generated release notes, and falls back to commit subjects only when the section is missing.
- Artifacts are versioned: `build/release/<version>/OriginLens-<version>.dmg`. Existing output folders are moved aside,
  never deleted.
- Tag the release commit: `git tag v0.4.4`.

## Release pipeline

```bash
scripts/release/release.sh
```

| Step | Script | What it does |
| --- | --- | --- |
| 1 | (inside `release.sh`) | `swift test` for the package |
| 2 | `build-archive.sh` | `xcodebuild archive` (Release, Hardened Runtime, URLs injected). Developer ID: `-exportArchive` with `method = developer-id`. Ad-hoc: the app is copied out of the archive and re-signed with `--options runtime --sign -` |
| 3 | `package-dmg.sh` | Draws the window background (`dmg/background.swift`) and builds a compressed DMG with `dmgbuild` (`dmg/settings.py`): the app, an `/Applications` link, icon positions, the app's icon on the volume. Checks the app's signature inside the image. Signs the DMG (Developer ID only); creates a ZIP with `ditto` |
| 4 | `notarize.sh` | `xcrun notarytool submit --wait`; prints the notary log if not accepted. **Skipped in ad-hoc mode** |
| 5 | `staple.sh` | `xcrun stapler staple` + `validate` on the DMG. **Skipped in ad-hoc mode** |
| 6 | `verify.sh` | `codesign --verify --deep --strict`, Hardened Runtime flag, no `get-task-allow`, entitlements. Developer ID: also Apple authority, `spctl --assess` and stapler validation. Ad-hoc: requires the `adhoc` flag instead, and reports the expected Gatekeeper rejection as a warning |
| 7 | `checksum.sh` | `shasum -a 256` → `*.sha256` files |
| 8 | `release-notes.sh` | Writes `RELEASE_NOTES.md` (the `CHANGELOG.md` section for this version, download URL, checksum). It no longer touches `landing-page/`: the site changes only in `publish-site.sh` |
| 9 | (inside `release.sh`) | Records the verified files and their SHA-256 in `build/release/<version>/VERIFIED`, which `publish-site.sh` requires |

Useful flags and variants:

- `scripts/release/release.sh --adhoc` — the free path (implies `--skip-notarization`).
- `scripts/release/release.sh --skip-notarization` — Developer ID signing without submitting to Apple (a local dry run;
  the result will not pass Gatekeeper elsewhere).
- `scripts/release/sign.sh path/to/OriginLens.app` — re-sign inside-out with Hardened Runtime and timestamp.
- To notarize a ZIP distribution, submit the ZIP with `notarize.sh`; ZIPs cannot be stapled, so staple the app bundle
  before zipping if offline verification matters.

## Publishing

The source is licensed under MIT. Cloudflare Pages serves the built website. GitHub Releases hosts the installers.

The website never announces a version before its files exist, have been verified and have been checked by hand.

1. Build and verify the release (`scripts/release/release.sh`); with a Developer ID, notarize it. The pipeline
   records what passed in `build/release/<version>/VERIFIED` and changes nothing on the website.
2. Run the manual checks of `docs/qa/QA-<version>.md` on the built artifacts and record what you observed. Tests on
   invented data do not stand in for them. M3 to M8 can be run automatically on the real installed build: install
   it, quit OriginLens, leave the Mac alone and run `scripts/qa/run-release-checks.sh` — it moves only its own test
   data to the real Trash, puts it back, checks the skipped items, the duplicates and deleting saved data, and prints
   what it observed. M5 runs only while Full Disk Access is on, and M8 only while History
   holds nothing but the checks' own cleanups. A blocking check can only be PASS, with what was observed written
   down; it cannot be waived.
3. Review the privacy policy (`landing-page/privacy.html`) and remove every `OWNER-REVIEW` marker once its part is
   confirmed.
4. Write the version's entry for the release notes page in `landing-page/release-notes/<version>.html`.
5. Publish the verified artifacts to GitHub Releases and update the site metadata:
   ```bash
   scripts/release/publish-site.sh            # an ad-hoc build, or a notarized Developer ID build
   bash landing-page/build.sh                 # assembles landing-page/dist
   ```
   `publish-site.sh` refuses unless the files are the verified ones, the privacy policy has no placeholder text and
   no `OWNER-REVIEW` marker, and every blocking check in `docs/qa/QA-<version>.md` is PASS with an observation. Then it copies
   the files and checksum files to the GitHub Release, writes its URLs, version, size and checksums into `config.json`
   and into the pages (so visitors without JavaScript see the same), and inserts the release notes entry. With a Developer ID
   the script refuses a build Apple has not notarized; in the ad-hoc mode it
   checks that the image really holds the ad-hoc build the download page describes.
6. Build and inspect `landing-page/dist`, then commit; Cloudflare Pages deploys the site on the next push to `main`. The download buttons and `/download` redirect
   point to the GitHub Release assets; installers and checksums are not committed to the source history.
7. On the live site: `/download` leads to the new disk image, the checksums on the page (also with JavaScript turned
   off) match the files, and the privacy policy and release notes are current.
8. Download the published file on a clean Mac (or a new user account), verify the checksum against the page
   and open it.
   - Developer ID build: Gatekeeper should say “Apple checked it for malicious software”.
   - The disk image opens to a window with the app, an arrow to Applications and the first-launch note; nothing in
     it is hidden by the Finder's path bar or status bar when those are turned on.
   - Ad-hoc build: the disk image opens without a warning (it is unsigned, so Gatekeeper does not assess it; a signed
     ad-hoc image would be rejected and need its own **Open Anyway**). macOS refuses the app's first launch, and the
     download page must say so — open the app once, then **System Settings › Privacy & Security › Open Anyway**. On
     macOS 15 and later the old Control-click ▸ Open shortcut no longer works for an app that is not notarized.

## Testing a build on your own Mac

`scripts/release/install-local.sh` installs the version's exported app into `/Applications`. The copy never passes
through a download, so it has no quarantine flag and Gatekeeper asks nothing. It is re-signed with the Apple
Development certificate from the login keychain when there is one (free with any Apple ID; override with
`LOCAL_SIGNING_IDENTITY`), so macOS keeps Full Disk Access from one build to the next. That copy is for your own Mac
only: what other people download is the unchanged ad-hoc DMG or ZIP.

Nothing else is published: no source, no git history, no `release.env`, no keys. `landing-page/build.sh` fails
if a certificate, key or `.xcconfig` ever appears in its output.

## Knowledge packs

The knowledge pack that ships inside the app is generated by `knowledge-pipeline build` and covered by the app's own
tests. Publishing an updated pack between releases is optional:

```bash
cd knowledge-pipeline
swift run knowledge-pipeline build && swift run knowledge-pipeline regress
swift run knowledge-pipeline sign --key ~/.originlens-keys/knowledge.ed25519.key --key-id knowledge
```

Upload `build/OriginLens-Knowledge-<version>.olknowledge` next to the app downloads with its SHA-256, and put the public
key descriptor into `ORIGINLENS_KNOWLEDGE_KEYS` (via `Config/OriginLens.local.xcconfig`) so shipped builds accept it.
Users install a pack from Settings › Knowledge; there is no downloader. Never commit the private key.

## Updates

OriginLens does not update itself. “Check for Updates…” opens the release notes page. If automatic updates are added later:

- put the updater behind a replaceable protocol (for example `UpdateProvider`) outside scanning and cleanup code;
- use signed update feeds (Sparkle 2 with EdDSA-signed appcasts served over HTTPS);
- verify the Developer ID signature and notarization of the downloaded app before installation;
- never download and execute arbitrary scripts, and keep the feature optional with a visible setting;
- add the `com.apple.security.network.client` entitlement and update the privacy documents.

## Verification status of this repository

For 0.4.7, see the [release QA record](qa/QA-0.4.7.md).

Last full verification on macOS 27.0.1 with Xcode 27.0, on 2026-09-30:

| Step | Status |
| --- | --- |
| Package tests (`swift test --package-path OriginLensKit`) | 236 passed, 1 skipped: the opt-in scan of the whole startup disk (`ORIGINLENS_SCAN_WHOLE_DISK=1`), with the Data volume counted once |
| Pipeline tests (`swift test --package-path knowledge-pipeline`) | 16 passed |
| Knowledge pipeline (`validate`, `review`, `regress`, `build`) | 20 entries, 17 sources, 11 regression cases passed, pack version 1 |
| UI tests (`xcodebuild test … -destination 'platform=macOS'`) | 23 passed (needs an unlocked session and Automation Mode) |
| Release build (`-configuration Release`) | Succeeded: universal, Hardened Runtime, sandboxed, no network entitlement, knowledge pack bundled |
| Installed Release app (`scripts/qa/run-release-checks.sh`) | 0.4.6: the real move to the Trash, Put Back, skipped items, duplicates and deleting saved data passed (M3, M4, M6, M7, M8 in `docs/qa/QA-0.4.6.md`) |
| Full pipeline (`scripts/release/release.sh --adhoc`) | Completed for 0.4.6 (build 10): `flags=0x10002(adhoc,runtime)`, sandboxed without network, identity and links checked, no test-only entry points; unsigned DMG and ZIP with `.sha256` files, recorded in `VERIFIED`. For 0.4.5, a fresh clone built an identical `Info.plist` and entitlements |
| Developer ID signing, notarization, stapling | Not performed. No artifact, document or page here claims to be notarized. |

Rechecked on 2026-10-30, on macOS 27.2 with Xcode 27.2: package tests 236 passed and 1 skipped, pipeline tests 16
passed, and UI tests 23 passed. The other steps were not repeated.

## Release checklist

- [ ] `swift test --package-path OriginLensKit` passes
- [ ] UI tests pass (`xcodebuild test -project OriginLens.xcodeproj -scheme OriginLens -destination 'platform=macOS'`)
- [ ] Manual checks recorded in `docs/qa/QA-<version>.md`; every blocking one (M2 when the identity changes, M3, M4, M6) PASS with what was
      observed; none waived
- [ ] Privacy policy reviewed: no placeholder text, no `OWNER-REVIEW` marker left
- [ ] Release notes entry written in `landing-page/release-notes/<version>.html`
- [ ] Version and build number bumped; rule catalog version bumped if rules changed; rule reference regenerated
- [ ] Knowledge pack rebuilt and verified: `cd knowledge-pipeline && swift run knowledge-pipeline validate && swift run knowledge-pipeline build && swift run knowledge-pipeline regress`
- [ ] Platform-terms reviews in `knowledge-pipeline/policy/platform-terms.json` are current (under a year old) and signed
      off by a person, and every entry has a fresh `knowledge-pipeline review`
- [ ] `docs/SOURCE_ATTRIBUTION.md` regenerated and every source link still resolves
- [ ] No placeholder URL anywhere (`verify.sh` checks the app's links; the About window shows no warning)
- [ ] `scripts/release/publish-site.sh` has published the verified build, and the checksums on the page — with and
      without JavaScript — match the files
- [ ] `release.sh` completed and `verify.sh` passed (Developer ID: notarization accepted and tickets stapled;
      ad-hoc: the Gatekeeper rejection is reported as a warning and the download page explains the first launch)
- [ ] Checksums published and match the uploaded files
- [ ] Landing page deployed; download, privacy, release notes and support links work
- [ ] Privacy policy and security contact reviewed
- [ ] Git tag pushed
