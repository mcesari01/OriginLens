# OriginLens

**Understand your Mac before you delete anything.**

<a href="https://originlens.pages.dev/download"><img src="docs/assets/download-for-macos.svg" width="200" alt="Download for macOS"></a>

Public beta · free · macOS 14 Sonoma or later, tested on Apple silicon with macOS 27, with migration also checked on Sonoma 14.8.7 ·
[release notes](https://originlens.pages.dev/releases)

Source code is available under the [MIT License](LICENSE).

OriginLens is a free, native macOS disk-usage analyzer and safe-cleanup assistant. It maps what uses space, recognizes
caches, logs, developer artifacts, downloads, duplicates and user data, and explains for every item **what it is, why it
exists, and how risky it would be to remove** — before suggesting any cleanup.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/explorer-dark.png">
    <img src="docs/screenshots/explorer-light.png" width="100%" alt="The storage map of a Caches folder; the inspector says the Spotify cache is low risk to remove, but changed recently and may be in use">
  </picture>
</p>

- Free: no payment, account, license key, ads, usage limits or locked features. An optional “Support development”
  link to Ko-fi never unlocks anything.
- Private: scans run locally, results stay on the Mac, the app makes no network connections and has no telemetry.
- Conservative: system files, keychains and credentials are protected; unknown items require review; cleanup only moves
  items to the Trash after an explicit review, with a journal and Put Back.
- Complete: removing an app also finds what it left in your Library — matched by bundle identifier or exact name, each
  item shown with what it holds and how it was matched.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.png">
    <img src="docs/screenshots/overview-light.png" width="49%" alt="Overview: the disk, how much a cleanup could free, and the largest categories">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/suggestions-dark.png">
    <img src="docs/screenshots/suggestions-light.png" width="49%" alt="Suggestions: caches that can be recreated, each with its risk, its size and a warning when it changed recently">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/review-dark.png">
    <img src="docs/screenshots/review-light.png" width="49%" alt="Cleanup review: five items to move to the Trash, with a dry run and a confirmation">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/uninstall-dark.png">
    <img src="docs/screenshots/uninstall-light.png" width="49%" alt="Uninstall: an app and what it left in the Library, each item with how it was matched and its risk">
  </picture>
</p>

<p align="center"><sub>The screenshots show an invented Mac: its files and sizes, and apps such as Lumora, are made up.</sub></p>

## Build and run

Xcode 16 or later, no third-party dependencies.

```bash
open OriginLens.xcodeproj          # then Product › Run (scheme “OriginLens”)
```

Debug builds are signed ad hoc, so no Apple Developer account is needed. The app runs in the App Sandbox: the first scan
asks you to confirm the folder. To try it on invented data instead of your own, launch a Debug build with
`-OriginLensUITestMode` ([details](docs/DEVELOPMENT.md#demo-and-ui-test-mode)).

## Tests

```bash
swift test --package-path OriginLensKit          # 236 tests, ~20 s
swift test --package-path knowledge-pipeline     # 16 tests
xcodebuild test -project OriginLens.xcodeproj -scheme OriginLens -destination 'platform=macOS'   # 23 UI tests, ~7 min
scripts/qa/run-release-checks.sh                 # M3–M8 on the installed Release build
```

The UI tests take over mouse and keyboard, and need an unlocked session and macOS Automation Mode. Results for the
current version: [verification status](docs/RELEASE.md#verification-status-of-this-repository).

## How it works

- **Scan.** Folders are read in parallel, without following symbolic links or opening online-only cloud folders.
  Results appear while the scan runs and are saved as it goes.
- **Classification.** A policy nothing can override protects system files, keychains and credentials. Then 84 rules
  recognize what an item is, and a second stage adds evidence: age, recent activity, what a folder holds, which app
  owns it.
- **Cleanup.** You review the exact list, can do a dry run, and confirm. Each item is checked once more, then moved to
  the Trash, never deleted; a journal and Put Back undo it.
- **Uninstall.** Finds what an app left in `~/Library`, matched only by bundle identifier, shared container or exact
  name.
- **Permissions.** App Sandbox, no network entitlement, no administrator rights. Full Disk Access is optional; without
  it macOS hides Mail, Messages and similar data.

| Safety level | Meaning | Suggested? |
| --- | --- | --- |
| Safe | Strong evidence the data is regenerable and unused (stale, owner not running) | Yes |
| Low risk | Normally regenerated; may cause re-downloads or slower next launch | Yes |
| Review required | Possibly removable, but only the user can confirm | For review |
| Unknown | Not recognized; treated as important | Only large items, for review |
| High risk | Likely user data or settings | Never (listed as “Large but important”) |
| Protected | System-critical or sensitive | Never; cannot be added to a review |

## Release

```bash
scripts/release/release.sh --adhoc                  # build, verify, DMG and ZIP with checksums; publishes nothing
scripts/release/publish-site.sh --adhoc <version>   # puts the verified build on the website
```

Releases are signed ad hoc: free, but not notarized, so on first launch macOS asks the user to allow the app in
System Settings › Privacy & Security › Open Anyway. `publish-site.sh` refuses until the manual checks in
`docs/qa/QA-<version>.md` pass. See [docs/RELEASE.md](docs/RELEASE.md).

## Website

`landing-page/` is published on [originlens.pages.dev](https://originlens.pages.dev). Only its built output goes
online, never the source; see [landing-page/README.md](landing-page/README.md).

## Documentation

- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) — architecture, scanning, classification, adding rules, links, localization, screenshots
- [docs/RELEASE.md](docs/RELEASE.md) — release process and checklist
- [docs/PRIVACY_SECURITY.md](docs/PRIVACY_SECURITY.md) — privacy summary, threat model and security decisions
- [docs/KNOWLEDGE_LAYER.md](docs/KNOWLEDGE_LAYER.md) — the community-knowledge layer, with its [schema](docs/KNOWLEDGE_SCHEMA.md), [source policy](docs/COMMUNITY_SOURCE_POLICY.md), [sources](docs/SOURCE_ATTRIBUTION.md), [search privacy](docs/EXTERNAL_SEARCH_PRIVACY.md) and [curation pipeline](knowledge-pipeline/README.md)
- [docs/CLASSIFICATION_RULES.md](docs/CLASSIFICATION_RULES.md) — generated rule reference
- [docs/KNOWN_LIMITATIONS.md](docs/KNOWN_LIMITATIONS.md) — known limitations
- [docs/QA_CHECKLIST.md](docs/QA_CHECKLIST.md) — manual QA checklist
