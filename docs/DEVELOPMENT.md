# Development

How OriginLens is built, for whoever works on it. The [README](../README.md) is the overview; releasing, privacy and
the knowledge layer have their own documents.

## Project structure

```
OriginLens.xcodeproj / project.yml   App target + UI-test target (XcodeGen spec)
App/OriginLens/                      SwiftUI app: environment, state controllers, views
App/OriginLensUITests/               XCUITest end-to-end tests
OriginLensKit/                       Swift package with all non-UI logic (unit-tested with `swift test`)
  Sources/OriginLensCore             Models, safety model, protected-path policy, scan tree, repositories
  Sources/OriginLensClassification   Rule catalog, classification engine (stage 1 + 2), provider abstraction
  Sources/OriginLensKnowledge        Community-knowledge layer: packs, evidence tiers, conflicts, search redaction
  Sources/OriginLensScanner          Enumerators, scan engine/coordinator, metadata, permissions, suggestions, duplicates
  Sources/OriginLensPersistence      SQLite store (sessions, nodes, journal, hash cache), UserDefaults repositories
  Sources/OriginLensCleanup          Cleanup planner, Trash service, write-ahead journal coordinator, recovery
  Sources/OriginLensUninstall        Installed applications, the data they leave behind, uninstall assessments
  Sources/OriginLensTestSupport      Synthetic fixtures (tests and UI-test mode)
  Sources/originlens-rules           Prints the rule reference (docs/CLASSIFICATION_RULES.md)
Config/                              xcconfig files (version, bundle id, links, signing)
scripts/release/                     Archive, sign, DMG, notarize, staple, verify, checksum, release notes, publish
scripts/qa/                          Release checks on the installed build
scripts/                             Screenshots, app icon, package strings
knowledge-pipeline/                  Separate package: curates sources and claims into signed knowledge packs
landing-page/                        The website
docs/                                Documentation
```

```mermaid
flowchart LR
    UI[SwiftUI views] --> Controllers[State controllers<br/>ScanController · SuggestionsController<br/>CleanupController · ExplorerController · …]
    Controllers --> Coordinator[ScanCoordinator / ScanRun]
    Coordinator --> Engine[ScanEngine<br/>bounded thread pool]
    Engine --> Enumerator[BulkFileEnumerator<br/>getattrlistbulk, O_NOFOLLOW]
    Engine --> Classifier[ClassificationEngine<br/>stage 1 rules]
    Engine --> Tree[(ScanTree<br/>struct-of-arrays)]
    Coordinator --> Repo[(SQLiteStore)]
    Controllers --> Suggestions[SuggestionEngine<br/>stage 2 explanations]
    Suggestions --> Knowledge[KnowledgeBaseClassificationProvider<br/>curated entries · sources · conflicts]
    Knowledge --> Guard[SafetyGuard.constrainRefinement]
    Guard --> Policy
    Controllers --> Cleanup[CleanupCoordinator<br/>planner · journal · Trash]
    Cleanup --> Policy[ProtectedPathPolicy]
    Classifier --> Policy
```

- **Small controllers.** `AppModel` only wires focused `@Observable` controllers together. The logic lives in the
  package, behind protocols (`ScanSessionRepository`, `CleanupJournalRepository`, `TrashService`, `FileEnumerator`,
  `ApplicationInventory`, `ClassificationProvider`), so it can be tested and replaced.
- **Two-stage scanning.** Stage 1 lists folders with `getattrlistbulk(2)` on a bounded pool of dedicated threads (never
  the main thread or the Swift concurrency pool), classifies each entry with the rules and streams it into a
  lock-protected `ScanTree`. Sizes reach the ancestors at once, so partial results stay consistent. Files under 256 KB
  are summarized per folder and category to bound memory. Stage 2 (explanations, metadata, owning app, duplicates) runs
  only for inspected items and suggestions.
- **Persistence.** Changed nodes are written in one SQLite transaction every two seconds (WAL). After a crash the
  session is marked *interrupted* and restores as a partial tree.
- **Cancellation** closes the work queue; unfinished folders become *partial* within milliseconds.

## Building

From the command line:

```bash
xcodebuild -project OriginLens.xcodeproj -scheme OriginLens -configuration Debug -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/OriginLens.app
```

The generated project is committed. After adding files or targets, regenerate it from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Demo and UI-test mode

Debug builds accept `-OriginLensUITestMode`: a synthetic home folder in the app's temporary directory, in-memory
storage, a simulated Trash and recorded links. `-OriginLensFixture empty|large|duplicates|showcase` picks another data
set, `-OriginLensSkipOnboarding` skips the welcome screen and `-OriginLensSlowScan` slows the scan down. Nothing outside
the fixture is scanned or moved, and if the fixture cannot be created the app stops instead of using your data.
Release builds ignore these arguments.

## Tests

- Unit and integration tests build synthetic trees in the temporary directory (`FixtureBuilder`, `SampleHome`) and
  never touch the real home folder or Trash; cleanup tests use `SimulatedTrashService`.
- Performance tests cover a 100,000-file tree, deep nesting, many small files, huge sparse files, permission failures,
  symbolic-link loops, interrupted scans and classification speed. `ORIGINLENS_PERF_SCALE=5` makes the trees bigger.
- UI tests drive the sandboxed Debug app in UI-test mode and navigate with the Go menu (⌘1–⌘8). They take over mouse and
  keyboard and need an unlocked session, permission to control the computer and macOS Automation Mode (see
  [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md)).
- `scripts/qa/run-release-checks.sh` runs M3–M8 of `docs/qa/QA-<version>.md` on the Release build installed in
  `/Applications`, with the real Trash and its own test data.

## Scan scope

A scan covers one place: the home folder (default), Desktop, Documents, Downloads, Library, `~/Library/Developer`,
Applications, the whole startup disk, or a folder or volume chosen in the folder panel. It never follows symbolic links,
never enters another volume mounted inside the scope (unless enabled), checks each folder's identity before listing it
and skips exclusions. Online-only cloud folders (marked dataless) are never opened: listing one makes the provider
download its contents list.

The startup disk is a read-only System volume at `/` joined to the Data volume by firmlinks. The scanner recognises a
firmlink by the `SF_FIRMLINK` flag and a mount point by its mount status, follows firmlinks, and stays out of
`/System/Volumes/Data` in a scan of `/`, which would otherwise be counted twice. See `StartupDisk.swift` and
`VolumeBoundaryTests`.

## Classification

Each item gets a category (a path such as *Developer Artifacts › Xcode › DerivedData*), a safety level, confidence,
risk, an explanation, its evidence, a recommended action and the rule that produced it. Three layers, in order:

1. **`ProtectedPathPolicy`**: protections nothing can override (system locations, the home folder and its structural
   folders, keychains and credentials, other users, volume roots), and a high-risk floor for preferences, personal app
   data and cloud-synced folders.
2. **Rules** (`StandardRules*.swift`, 84 of them): path globs, kinds, extensions, markers such as a sibling
   `package.json` or an own `pyvenv.cfg`, minimum size.
3. **Stage 2 evidence**: age and recent activity, what a folder holds (credentials, repositories, databases), hard
   links, the owning app and whether it runs, download metadata.

The rule table is generated into [CLASSIFICATION_RULES.md](CLASSIFICATION_RULES.md).

### Adding a rule

1. Add a `rule(...)` to `OriginLensKit/Sources/OriginLensClassification/Rules/StandardRules.swift` or
   `StandardRules+Developer.swift`: a unique identifier, a priority, the narrowest conditions possible, evidence and an
   explanation (`{name}`, `{origin}` and `{parent}` are available). Low risk is only for data that gets recreated; when
   in doubt, use `.reviewRequired`.
2. Add a match and a near miss to `Tests/OriginLensClassificationTests/StandardRulesTests.swift`.
3. Bump `RuleCatalog.version`, so saved scans are classified again.
4. Regenerate the reference: `swift run --package-path OriginLensKit originlens-rules > docs/CLASSIFICATION_RULES.md`.
5. Run the package tests; they enforce the catalog's invariants.

### Adding a classification provider

Everything goes through `ClassificationProvider`. The rules decide; other providers are merged by `SafetyGuard`, which
can only make a result stricter. An on-device model (see `LocalMLClassificationProvider`) reads only the metadata in
`ClassificationContext`, never file contents, is registered in `ClassificationCoordinator(assistants:)` when
`IntelligenceSettings.localModelEnabled` is on, and needs tests proving it cannot relax safety
(`ClassificationProviderTests`).

A remote provider must be off by default, require `remoteProviderEnabled` and a recorded consent date, send only
`RemoteLLMClassificationProvider.redactedPayload(for:)`, fall back to the rules silently and never decide a deletion.
It also needs the `com.apple.security.network.client` entitlement and updated privacy documents.

## Cleanup

Right before the move, every item is checked again: protection policy, still there, same inode, no symbolic link on the
path, inside the scan scope, not locked, not already in the Trash, not the last copy of a duplicate. Items are moved with
`FileManager.trashItem`, never deleted. A write-ahead journal records each item before and after the move, and the next
launch settles an interrupted operation.

## Uninstaller matching

| Match | The item |
| --- | --- |
| Bundle identifier | is named `com.vendor.App` (or `.plist`, `.savedState`, `.binarycookies`) |
| Shared container | is a group container named `TEAMID.com.vendor.App` |
| Exact app name | is a folder named exactly like the app in Application Support, Caches, Logs or Autosave Information |

There is no prefix or substring guessing (`com.vendor.App-helper` belongs to something else), and a name match is
labelled as one and never preselected. Only these Library folders are searched: Application Support, Caches,
Containers, Group Containers, Preferences (with ByHost), Saved Application State, HTTPStorages, WebKit, Cookies, Logs,
Application Scripts, LaunchAgents and Autosave Information. Apple's apps are refused, and so is an app that is running.

Each item is classified like any other file. Settings and the app bundle come out as high risk and need their own
confirmation, protected items are listed as kept, and the selection goes through the normal cleanup review.

## Links

Links are compiled into `Info.plist` from `Config/OriginLens.xcconfig`:

```
ORIGINLENS_SUPPORT_URL = https:/$()/ko-fi.com/csrworksapp
ORIGINLENS_WEBSITE_URL = https:/$()/originlens.pages.dev
ORIGINLENS_PRIVACY_URL = https:/$()/originlens.pages.dev/privacy.html
ORIGINLENS_RELEASE_NOTES_URL = https:/$()/originlens.pages.dev/releases.html
ORIGINLENS_DOWNLOAD_URL = https:/$()/originlens.pages.dev/download
ORIGINLENS_CONTACT_URL = https:/$()/originlens.pages.dev/contact
```

`//` starts a comment in xcconfig files, hence `https:/$()/`. The release scripts take the same values from
`scripts/release/release.defaults.env`; the git-ignored `Config/OriginLens.local.xcconfig` or `release.env` can override
them. `ExternalLinkPolicy` accepts only `https` URLs with a host and treats `.invalid` and `example.com` as
placeholders, which makes the About window warn. `/download` always redirects to the newest disk image, so an old copy
of the app never links to a removed file. The support card appears only in About, in Settings, after a cleanup and
(dismissibly) after a scan; it never blocks anything and only opens the browser.

## Localization

English is the development language. Package strings go through `L10n.string(key, default)` and are listed in
`OriginLensKit/Sources/OriginLensCore/Resources/en.lproj/Localizable.strings`; regenerate that file with
`python3 scripts/generate_package_strings.py`. App strings use `String(localized:)` and live in the String Catalog
`App/OriginLens/Resources/Localizable.xcstrings`. To add a language, copy the package file to `<language>.lproj/` and
add the language to the catalog.

## Screenshots

`scripts/screenshots.sh` builds a Debug app, opens it on an invented Mac (`App/OriginLens/Environment/ShowcaseHome.swift`:
about 190 GB of APFS clones and a few made-up apps) and has it photograph its own window in light and dark, into
`docs/screenshots/` and `landing-page/assets/screenshots/`. It takes about five minutes. Leave the Mac alone meanwhile:
a window in the background is drawn inactive, and the script checks for that.
