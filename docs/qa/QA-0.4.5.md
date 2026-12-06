# OriginLens 0.4.5 — manual QA record

Automated tests run on invented data, a simulated Trash and one Mac. They do not show that the shipped app behaves on
someone else's Mac, with the real Trash, after an update, or on older systems. These checks do, and nothing here may be
marked PASS unless a person ran it and wrote down what happened.

**Gate.** `scripts/release/publish-site.sh 0.4.5` refuses to publish while any check marked *Blocking: yes* is not
`PASS` with what you saw written under **Observed**, and while any check is `FAIL`. Blocking checks cannot be waived:
they pass, or the release stays unpublished. Change a result only after running the check.

**Release constraints:**

- This build uses an ad-hoc signature and has no Apple notarization.
- No Mac or virtual machine with macOS 14 Sonoma is available.
- 0.4.5 is released as a transparent **public beta**, not as a fully verified production release. The website, the
  disk image and the release notes say it is a public beta, not notarized, that macOS asks for Open Anyway (an
  administrator may need to confirm) again after each update, and that Full Disk Access may need to be granted
  again after an update. The website and the release notes say it is intended for macOS 14 or later but has been
  tested only on macOS 27 with Apple silicon, and that macOS 14 to 26 and Intel Macs are not verified.
- The deployment target stays macOS 14.0; it is not changed to hide the missing tests.
- Only what is strictly necessary blocks publication: M3, M4 and M6 — the real move to the
  Trash, Put Back without Full Disk Access, and failed and skipped items — must pass on a real Mac with the Release
  artifact, because that is where users' files move. They cannot be waived. The other checks are recommended, not
  required. UI tests on invented data with a simulated Trash do not count as any of them.

**Artifacts under test:** `build/release/0.4.5/OriginLens-0.4.5.dmg` and `.zip`, the files recorded in
`build/release/0.4.5/VERIFIED` (their SHA-256 must match). Test the Release artifact, never a Debug build.

## Record

| ID | Blocking | Check | Result |
| --- | --- | --- | --- |
| M1 | no | Clean first launch of a browser-downloaded artifact | PENDING |
| M2 | no | Update from 0.4.4 to 0.4.5 | PENDING |
| M3 | yes | Real Move to Trash with the Release build | PASS |
| M4 | yes | Put Back from History without Full Disk Access | PASS |
| M5 | no | Put Back from History with Full Disk Access | PENDING |
| M6 | yes | Failed and skipped items | PASS |
| M7 | no | Duplicates | FAIL — found after publication (2026-09-30): opening Duplicates quits the app; fixed in 0.4.6 |
| M8 | no | Delete saved data | PENDING |
| M9 | no | macOS 14 Sonoma smoke test | NOT RUN — no macOS 14 Mac or VM available; disclosed as unverified |
| M10 | no | Intel or Rosetta smoke test | NOT RUN — disclosed as unverified |
| M11 | no | Keyboard and VoiceOver | PENDING |
| M12 | no | Minimum window size and Reduce Motion | PENDING |

M9 and M10 are not blocking only because the website and the release notes say that 0.4.5 is intended for macOS 14 or
later but has been tested only on macOS 27 with Apple silicon, and that macOS 14 to 26 and Intel Macs are not
verified. If those statements are removed, M9 and M10 become blocking.

## Already verified, automatically or on the build Mac (2026-09-28)

These were run and passed. They are not substitutes for the checks above.

| ID | What | Result |
| --- | --- | --- |
| A1 | `swift test --package-path OriginLensKit` | 234 passed, 1 skipped (the opt-in whole-disk scan) |
| A2 | `swift test --package-path knowledge-pipeline`; `validate`, `build --dry-run` (no content change), `regress` | 16 passed; 11 regression cases passed |
| A3 | UI tests on invented data with a simulated Trash (`xcodebuild test`), at commit `e20894c` | 21 of 21 passed: 13 in a full run, and the 8 that a locked screen had stopped (“Failed to activate application”) in a second run with the screen unlocked. They include the grouped map blocks and their list, deleting saved data and a failed deletion |
| A4 | `scripts/release/release.sh --adhoc` at commit `e20894c` | Completed; `VERIFIED` records `OriginLens-0.4.5.dmg` `ce4b8285a8e0b90d701587eecf6fa4d24ae2f42e44ac4c07c1cd2ae9af48c306` and `.zip` `2e7769bf371cdf3409fab7a732536886abc4061558fa7788828452d720d8cfc9` |
| A5 | `verify.sh`: signature, Hardened Runtime, entitlements, architecture, identity, links, test-only code | `x86_64 arm64`; `flags=0x10002(adhoc,runtime)`; sandbox, user-selected read-write, app-scope bookmarks, no network; bundle identity matched the release configuration; download link `https://originlens.pages.dev/download`; no UI-test entry point, fixture builder, snapshot automation or failure injection |
| A6 | Artifacts | `.sha256` files match; `hdiutil verify` passes; the DMG is unsigned (UDZO); the app in the DMG, in the ZIP and in `export/` are identical and pass `codesign --verify --deep --strict` |
| A7 | Disk image window on the build Mac (macOS 27, Dark Mode, path and status bars on) | Opens to the arrow and the four-line first-launch note (public beta, not notarized, Open Anyway with possible administrator confirmation, again after each update, Full Disk Access); nothing hidden |
| A8 | Simulated download (quarantine flag set by hand): `spctl` and `syspolicy_check` | App rejected, as expected for an ad-hoc build: “Adhoc Signed App”, “Notary Ticket Missing” (Fatal). This is the assessment, not the dialogs a person sees: see M1 |
| A9 | Fresh clone, without the git-ignored files | Same resolved configuration; `build-archive.sh --adhoc` produced an identical `Info.plist` and entitlements |
| A10 | `publish-site.sh` gates, in that clone | Refused a modified DMG, a privacy policy with review markers, PENDING blocking checks, a blocking check marked WAIVED, a PASS with nothing under Observed, and a FAIL; with every blocking check PASS and observed (simulated only in the clone) it wrote config, downloads, the pages' values and the 0.4.5 entry, and `/download` pointed at 0.4.5. No real check was marked there |

**Not done on the build Mac, on purpose: launching the Release build.** It shares its container, and so its saved
folder permissions, with the copy installed in `/Applications` (signed differently). When a saved folder permission
cannot be opened, OriginLens forgets it; an ad-hoc build may be unable to open permissions saved by another build, so
launching it here could remove the installed copy's folder permissions. M1 and M2 cover the launch on a clean Mac or
account, and M2 must note whether folder permissions survive an update.

## Test data

Use only this data for the destructive checks. Nothing else on the Mac should be selected.

```bash
# Regenerable-looking cache data, a fake application (classified high risk), and folders for skips and duplicates.
mkdir -p ~/Library/Caches/com.example.originlens-qa ~/OriginLensQA/Skips/Fake.app/Contents ~/OriginLensQA/Duplicates
for i in 1 2 3; do dd if=/dev/urandom of=~/Library/Caches/com.example.originlens-qa/blob-$i.cache bs=1m count=20; done
dd if=/dev/urandom of=~/OriginLensQA/Skips/Fake.app/Contents/payload bs=1m count=2
for name in locked changed deleted; do dd if=/dev/urandom of=~/OriginLensQA/Skips/$name.bin bs=1m count=2; done
dd if=/dev/urandom of=~/OriginLensQA/Duplicates/original.bin bs=1m count=12
cp ~/OriginLensQA/Duplicates/original.bin ~/OriginLensQA/Duplicates/copy.bin
dd if=/dev/urandom of=~/OriginLensQA/Duplicates/same-size-different.bin bs=1m count=12
```

To serve an artifact so that a browser downloads it (the browser adds the quarantine flag a real download has):

```bash
python3 -m http.server --bind 127.0.0.1 8000 --directory build/release/0.4.5
# then open http://127.0.0.1:8000/ in Safari and download the DMG
```

Afterwards: remove the QA items from the Trash and `rm -rf ~/OriginLensQA ~/Library/Caches/com.example.originlens-qa`.
Files smaller than 256 KB are grouped per folder and cannot be selected one by one, which is why the test files are
larger.

## Checks

### M1 — Clean first launch of a browser-downloaded artifact

Where: a Mac, a macOS virtual machine or a new user account on which this 0.4.5 build has never been opened.

1. Download `OriginLens-0.4.5.dmg` with Safari (served as above, or from the site once published). Check
   `xattr -p com.apple.quarantine ~/Downloads/OriginLens-0.4.5.dmg` prints a value, and `shasum -a 256` matches
   `VERIFIED`.
2. Open the disk image.
3. Drag OriginLens into Applications and open it from Applications.
4. System Settings › Privacy & Security › Security › Open Anyway; authenticate if asked; confirm.
5. Open it again from Applications.

Expected: the disk image opens without any Gatekeeper prompt, to the window with the arrow and the first-launch note.
Step 3 is refused (on macOS 15 and later: “Apple could not verify…”, buttons Done / Move to Trash). Step 4 offers
Open Anyway, may ask for an administrator's name and password, and the app then opens. Step 5 opens without asking.
Record the exact wording of every dialog, the macOS version, and whether an administrator was needed.

Observed:

### M2 — Update from 0.4.4 to 0.4.5

1. On a Mac without OriginLens, download 0.4.4 from `https://originlens.pages.dev` with Safari and install it (M1 steps).
2. Grant access to your home folder, turn Full Disk Access on, scan, and move
   `~/Library/Caches/com.example.originlens-qa/blob-1.cache` to the Trash with OriginLens (M3 steps).
3. Quit. Download 0.4.5 with Safari (served as above) and drag it into Applications, replacing 0.4.4. Open it.

Expected: macOS asks for Open Anyway again (a new ad-hoc build). Note any other prompt, especially one about accessing
data from other apps. After opening: History still lists the 0.4.4 cleanup and Put Back works for it; Settings ›
Scanning still lists the granted folder (or the app asks again — note which); the first screen and Diagnostics show
whether Full Disk Access still applies. If it does not, removing OriginLens from the Full Disk Access list and adding it
again must restore it.

Observed: not run as described (no second Mac with the public 0.4.4). Partial observation only, not a pass: on the
test Mac, after a locally signed 0.4.4 was replaced by the ad-hoc 0.4.5, the automated checks were never asked for
the home folder again, and Full Disk Access was reported as not granted.

### M3 — Real Move to Trash with the Release build

1. With the 0.4.5 Release build installed, scan the home folder.
2. Explorer › Library › Caches › `com.example.originlens-qa`: add the folder to the review.
3. Cleanup Review: run the dry run, then confirm and move to the Trash.

Expected: the dry run moves nothing (the folder is still there). After confirming, the folder is in the Finder's Trash,
gone from `~/Library/Caches`, and the results list it as moved with its size. Nothing else was moved.

Observed: 2026-09-29, macOS 27.0, Apple M4 Pro. Performed by `scripts/qa/run-release-checks.sh` (the UI test `ReleaseBuildManualChecks`, driving the Release build installed in /Applications — the executable of the verified 0.4.5 artifact, SHA-256 `3d22644e…` — with the real Trash and real files; Full Disk Access not granted). Before confirming, the review held only the test folder. After the dry run the folder was still in
`~/Library/Caches`. After confirming, the results said “1 items moved to the Trash” (62,9 MB) and on disk the folder
was no longer in `~/Library/Caches`. The Trash itself was not inspected: the test runner has no access to it.

### M4 — Put Back from History without Full Disk Access

1. Turn Full Disk Access off for OriginLens (System Settings › Privacy & Security › Full Disk Access), quit and reopen
   OriginLens.
2. History › the M3 operation › Put Back.

Expected: either the folder returns to `~/Library/Caches`, or a plain-language permission message appears and the item
stays in the Trash, from where it can be dragged back in the Finder. Record which. Nothing is lost either way.

Observed: same run as M3, Full Disk Access not granted (as the app's Diagnostics reported). History › Put Back returned
the folder to `~/Library/Caches`, holding `blob-1.cache`, `blob-2.cache` and `blob-3.cache`.

### M5 — Put Back from History with Full Disk Access

1. Move the folder to the Trash again with OriginLens (M3), turn Full Disk Access on, quit and reopen.
2. History › Put Back.

Expected: the folder is back at its original location with its three files; History marks it as restored.

Observed:

### M6 — Failed and skipped items

1. Scan `~/OriginLensQA` (Scan Folder or Volume…). Add `Skips/locked.bin`, `Skips/changed.bin`, `Skips/deleted.bin` and
   `Skips/Fake.app` (an application, so high risk) to the review.
2. Before confirming: `chflags uchg ~/OriginLensQA/Skips/locked.bin`;
   `rm ~/OriginLensQA/Skips/changed.bin && dd if=/dev/urandom of=~/OriginLensQA/Skips/changed.bin bs=1m count=2`;
   `rm ~/OriginLensQA/Skips/deleted.bin`. Leave `Fake.app`'s individual confirmation unticked.
3. Confirm and move to the Trash.

Expected: nothing of these is moved. The results give a reason for each: locked, changed since the scan, no longer
exists, and high risk not confirmed. `locked.bin`, `changed.bin` and `Fake.app` are still in place. Afterwards
`chflags nouchg ~/OriginLensQA/Skips/locked.bin`.

Observed: same run. The review planned the three `.bin` files and listed `Fake.app` as skipped (high risk, not
confirmed). Then `locked.bin` was locked (`uchg`), `changed.bin` replaced and `deleted.bin` removed. When the cleanup
was confirmed, OriginLens checked the files again, moved nothing, and the review listed all four as skipped, each with
its reason: “High-risk item. Confirm it individually in the review before it can be moved.” · “The item is locked
(Finder › Get Info › Locked). Unlock it first if you really want to remove it.” · “The item was replaced or changed
since the scan. Rescan before cleaning it up.” · “The item no longer exists at this location. It may have been moved
or removed already.” On disk `locked.bin`, `changed.bin` and `Fake.app` were still in place. The reasons appeared in
the review rather than on a results screen, because nothing was left to move; the same check made while items are
being moved is covered by the unit test `testFailuresAndLastMomentChangesAreReported`.

### M7 — Duplicates

1. Scan `~/OriginLensQA`, open Duplicates, start the analysis.
2. Select every copy of the group found and send them to the review.

Expected: exactly one group, `original.bin` + `copy.bin`; `same-size-different.bin` is not in it. With both copies
selected, the review keeps one and lists it as skipped (“last copy”). Files under 1 MB (or the threshold in Settings)
are ignored.

Observed: 2026-09-30, after 0.4.5 was published, macOS 27.0.1, Apple M4 Pro. Opening Duplicates (Go › Duplicates)
in the installed 0.4.5 Release build made OriginLens quit, before any analysis: AppKit stopped the app after too many
layout passes (`-[NSApplication _crashOnException:]` during `_layoutSubtreeWithOldSize:`). The Debug build does the
same, before and after a scan. Cause: the intro text's `fixedSize` gives the page a height that depends on its width,
outside a scroll view, so the split view renegotiated its minimum size on every pass. Preparing this check also
showed, in the code and then in a unit test of the planner, a second problem that the crash hid: the copy OriginLens
keeps has no checkbox in Duplicates, but it can be added from the Explorer, and then both copies were planned for the
Trash. Both are fixed in 0.4.6; the UI test `testEveryCopyOfADuplicateSelectedStillLeavesOne` covers both, and two
planner tests the second.

### M8 — Delete saved data

1. After M3–M7 (History has entries), open Settings › Privacy › Delete Scan History and Cached Data….
2. Read the confirmation, then confirm.

Expected: the confirmation says that OriginLens can then no longer put back items from earlier cleanups, that those
stay in the Trash and can be dragged out, and that no files are deleted or moved. After confirming, Settings says the
data was deleted, History is empty, and every file in `~/OriginLensQA`, in the caches folder and in the Trash is exactly
where it was. The button is unavailable while a scan is running.

Observed:

### M9 — macOS 14 Sonoma smoke test

Where: a macOS 14 virtual machine (free on Apple silicon with the Virtualization framework, for example UTM) or Mac.

Install as in M1, scan the home folder, then M3 and M5 on the test data.

Expected: the same as on macOS 27. On macOS 14 the first refusal reads “can't be opened because Apple cannot check it
for malicious software”, and Control-click › Open also works.

Observed:

### M10 — Intel or Rosetta smoke test

Where: an Intel Mac, or on Apple silicon a separate user account running
`arch -x86_64 /Applications/OriginLens.app/Contents/MacOS/OriginLens`.

Expected: the app opens, scans `~/OriginLensQA` and shows results; Activity Monitor shows it as Intel.

Observed:

### M11 — Keyboard and VoiceOver

Expected: every section opens with ⌘1–⌘8; the storage map can be focused and a block opened with Return; with
VoiceOver on, map blocks, safety labels and the review's buttons are read with meaningful names.

Observed:

### M12 — Minimum window size and Reduce Motion

Expected: at the smallest window size nothing is cut off or overlapping in Overview, Explorer, Suggestions, Uninstall
and Cleanup Review. With System Settings › Accessibility › Display › Reduce Motion on, the map changes without
zooming animations.

Observed:
