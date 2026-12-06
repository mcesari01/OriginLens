# Known Limitations

OriginLens is a public beta. These limitations are documented so users and contributors can judge its results and decide whether it fits their needs.

## Measurement

- **Clones and snapshots.** APFS clones share storage and local Time Machine snapshots can retain data. Sizes are the
  allocated size of each item, so cloned files may be counted more than once and removing an item may free less space
  than shown. Space is freed only when the Trash is emptied.
- **Small files are summarized.** Files below the retention threshold (256 KB by default) are grouped per folder and
  category as “N smaller items”; they cannot be inspected or selected individually. Lower the threshold in
  Settings › Scanning for more detail (uses more memory).
- **Hard links** are counted once, at the first link encountered; which link carries the size depends on scan order.
- **Purgeable space** reported by macOS is not modelled.
- **Dataless (iCloud) files** show logical size with (near) zero allocated size and are excluded from duplicates.

## Compatibility and distribution (public beta)

- **Compatibility.** OriginLens targets macOS 14 or later. Release checks ran on macOS 27 with Apple silicon. The 0.4.6 to 0.4.7 migration also passed in a macOS Sonoma 14.8.7 virtual machine on Apple silicon. Intel Macs and other macOS versions remain unverified.
- **First launch.** Releases use an ad-hoc signature and have no Apple notarization.
  macOS blocks the first launch until someone chooses Open Anyway in System Settings (an administrator may need to
  confirm), asks again after each update, and may drop Full Disk Access after an update. On a Mac managed by an
  organization, a policy can take away the Open Anyway choice, and then OriginLens cannot be opened there.
- **Public beta.** Until it is notarized and tested more widely, OriginLens is published as a public beta.

## Access

- **Sandboxed access** requires choosing each scan root once in the system folder panel. Choosing the Home folder covers
  everything inside it.
- **Privacy-protected locations** (Mail, Messages, Safari, other apps' containers) are skipped without Full Disk Access
  or opt-in; they appear in Diagnostics and totals are lower than actual usage. Some folders stay closed even with Full
  Disk Access, because macOS keeps them for its own services (for example `~/Library/Biome`, `~/Library/Trial`, parts
  of `/private/var/db`); Diagnostics says so when the permission is on.
- **Online-only cloud folders** (iCloud Drive, OneDrive, Dropbox…) are not opened, so files that exist only in the
  cloud are not listed. They take no space on the Mac until downloaded.
- **Other volumes** mounted inside the scan root are not entered by default — external disks, disk images, network
  volumes and the volumes macOS keeps for itself (virtual memory, Preboot, updates). Network volumes may be slow.
- **The whole startup disk** is measured through its firmlinks, so a scan of Macintosh HD stays below the “used” figure:
  APFS snapshots, purgeable space, the system's own volumes and folders OriginLens cannot read (other users' homes,
  root-only system folders) are not in the tree. The Overview states the difference.
- **Trash support** depends on the volume; on volumes without a Trash, items are skipped and reported as failed (never
  deleted).
- **Restore** needs access to the Trash folder, which macOS protects. With the home folder granted it worked without
  Full Disk Access in the 0.4.5 checks; when OriginLens was granted only a sub-folder, “Put Back” in OriginLens can fail
  with a permission message. The item is still in the
  Trash and can be dragged out of it in the Finder. Whether the Finder's own File › Put Back is offered for items
  OriginLens moved has not been verified. Deleting OriginLens's saved data (Settings › Privacy) also removes its
  record of past cleanups, so nothing from before can be put back from OriginLens afterwards.
- **Full Disk Access detection** in the sandbox needs a granted folder that covers the Home folder (Home itself or the
  whole disk); before that the status is shown as unknown, never as “Not granted”.
- **Folder permissions after an update.** OriginLens forgets a saved folder permission it cannot open. On macOS 27.0.1,
  when ad-hoc builds of 0.4.6 replaced 0.4.5 (copied in place, without the download prompts), the saved permission for
  the home folder still opened: nobody had to choose it again. macOS itself, though, asked again whether OriginLens may
  read the Downloads folder — its own privacy question, remembered per signature like Full Disk Access — and may do the
  same for Desktop and Documents. Other macOS versions are not verified; `docs/qa/QA-<version>.md` (M2) covers it.
- **Ad-hoc builds and permissions.** macOS remembers Full Disk Access for an app's signature. Every ad-hoc build has a
  different one, so after an update the switch in System Settings can still look on while it no longer applies: remove
  OriginLens from the list and add it again. The first screen says so whenever Full Disk Access is off. A Developer ID
  build (paid) keeps the permission across updates; so does a local copy installed with
  `scripts/release/install-local.sh` and the free Apple Development certificate.

## Classification

- Rules are deterministic and path-based. Apps that store caches in unusual places are classified by fallbacks or as
  unknown. Rule coverage focuses on common macOS, browser and developer tooling locations.
- “Actively used” relies on modification dates; macOS does not reliably update access dates, so an item read but not
  written recently may look idle.
- Orphaned app data detection only looks at `/Applications`, `/System/Applications` and `~/Applications`; apps installed
  elsewhere are not detected, so orphaned-container results always require review.
- Installer matching compares file names with installed app names and can miss renamed products.
- The local ML provider is an integration point without a model; remote classification is not implemented.

## Knowledge layer

- The knowledge pack is small and deliberately conservative: 20 entries covering common macOS, browser and developer-tool
  locations. Anything it does not describe is explained by the built-in rules alone, and the inspector says so.
- Entries are written in English and are not localized.
- Version applicability is only as good as what the curators recorded. Where OriginLens cannot determine an app's version
  it says the information may not apply rather than assuming it does.
- Community evidence in version 1 comes from two Apple Developer Forums threads. No Reddit or Stack Exchange source
  ships. Both adapters are disabled pending terms review
  (`"enabled": false`) and the pipeline refuses any source from them. See `docs/COMMUNITY_SOURCE_POLICY.md`.
- The 20 entries in knowledge pack version 1 have recorded human reviews dated 2026-09-27. The terms for enabled
  platforms were reviewed on that date. Reddit and Stack Exchange remain unverified: their adapters are disabled and
  no entries from those platforms ship. Recheck enabled platform terms and entry reviews before each release.
- Knowledge packs are installed from a file. There is no updater, and the app cannot fetch a pack itself.
- “Search community sources” opens a normal web search in the browser. OriginLens cannot see the results, so nothing it
  shows changes because of them.

## Interface

- The storage map shows up to 120 blocks per folder and two levels at once. Items beyond that limit, and items whose
  block would be under 24 points on its shorter side, are combined into one “N more items” block, which lists them
  when clicked; that block keeps their combined size, so it can itself be small when they weigh little.
- Rescanning a single folder keeps the rest of the tree as it was; totals elsewhere are not refreshed.
- After “Put Back”, sizes in the current results are not restored until the folder is rescanned.
- Only English strings are provided; all UI strings are localization-ready (`String(localized:)`, `Localizable.strings`).

## Testing and distribution

- UI tests require an **unlocked** GUI session and permission for the test runner to control the computer (System
  Settings or `automationmodetool`). While the screen is locked every test fails with “Failed to activate application”,
  and the Debug screenshot automation writes blank images, because the window server composites nothing. They cover the main flows against synthetic data only; real-disk behaviour (large home folders,
  Full Disk Access, external volumes) still needs the manual QA checklist.
- The Release executable still contains the (unreachable) synthetic-fixture types from `OriginLensTestSupport`, because
  Swift type metadata is not dead-stripped. UI-test mode itself is compiled out of Release builds.
- The public site is live at `https://originlens.pages.dev` and offers the ad-hoc build for download. Help and contact
  go through its contact page, by email; supporting development goes through Ko-fi.

- UI tests additionally require macOS Automation Mode (`automationmodetool enable-automationmode-without-authentication`,
  which prompts for authentication). When it is off, the runner fails to start with “Timed out while enabling automation
  mode” and no test executes.

- The uninstaller searches a fixed list of Library folders and matches by bundle identifier, shared-container name or
  exact application name. It does not read installer receipts, does not touch `/Library` or `/Library/LaunchDaemons`
  (those need administrator rights, which OriginLens never asks for), and does not find data an app stored under an
  unrelated name — a folder called `Acme` left by `com.acme.Editor` is not matched, because matching it would mean
  guessing. Removing an app's data from a sandboxed OriginLens also needs the home folder to have been granted once.

- Releases are signed **ad-hoc**. The artifacts are
  hardened, sandboxed and checksummed, but Apple has not notarized them, so macOS refuses the first launch on another
  Mac until the user allows the app in System Settings › Privacy & Security (on macOS 15 and later the old
  Control-click ▸ Open shortcut no longer works). A notarized build needs a paid Apple Developer Program membership;
  the scripts support it with `RELEASE_SIGNING="developer-id"` and it has not been run here.
- Automatic updates are not implemented; users check the release notes page.
