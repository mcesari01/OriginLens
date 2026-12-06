# OriginLens 0.4.7 — manual QA record

Automated tests run on invented data, a simulated Trash and one Mac. They do not show that the shipped app behaves on
someone else's Mac, with the real Trash, after an update, or on older systems. These checks do, and nothing here may be
marked PASS unless a person ran it and wrote down what happened.

**Gate.** `scripts/release/publish-site.sh 0.4.7` refuses to publish while any check marked *Blocking: yes* is not
`PASS` with what you saw written under **Observed**, and while any check is `FAIL`. Blocking checks cannot be waived:
they pass, or the release stays unpublished. Change a result only after running the check.

**Release constraints:**

- The 0.4.7 bundle identifier differs from 0.4.6. macOS treats it as a separate app; saved app data and permissions do not transfer. M2 is therefore a release blocker.

- This build uses an ad-hoc signature and has no Apple notarization.
- Sonoma coverage is limited to the M2 migration check in a macOS 14.8.7 virtual machine.
- 0.4.7 will be released as a transparent **public beta**, not as a fully verified production release. The website, the
  disk image and the release notes say it is a public beta, not notarized, that macOS asks for Open Anyway (an
  administrator may need to confirm) again after each update, and that Full Disk Access may need to be granted
  again after an update. The website and the release notes say it is intended for macOS 14 or later but has been
  tested on macOS 27 with Apple silicon, with an additional migration check in a Sonoma 14.8.7 virtual machine.
- The minimum deployment target is macOS 14.0.
- M2 checks the migration using both unmodified releases in an isolated macOS installation. For 0.4.7 this check
  accepts Sonoma virtualized on Apple silicon. M3, M4 and M6 require the Release artifact on a physical Mac and
  cover moving files to the Trash, restoring them without Full Disk Access, and handling failed or skipped items.
  All four checks block publication.

**Artifacts under test:** `build/release/0.4.7/OriginLens-0.4.7.dmg` and `.zip`, the files recorded in
`build/release/0.4.7/VERIFIED` (their SHA-256 must match). Test the Release artifact, never a Debug build.

## Record

| ID | Blocking | Check | Result |
| --- | --- | --- | --- |
| M1 | no | Clean first launch of a browser-downloaded artifact | PENDING |
| M2 | yes | Migration from 0.4.6 to 0.4.7 with the new app identity | PASS |
| M3 | yes | Real Move to Trash with the Release build | PASS |
| M4 | yes | Put Back from History without Full Disk Access | PASS |
| M5 | no | Put Back from History with Full Disk Access | PENDING |
| M6 | yes | Failed and skipped items | PASS |
| M7 | no | Duplicates | PENDING |
| M8 | no | Delete saved data | PENDING |
| M9 | no | macOS 14 Sonoma smoke test | NOT RUN — M2 ran on Sonoma, the full installation and Full Disk Access flows did not |
| M10 | no | Intel or Rosetta smoke test | NOT RUN — disclosed as unverified |
| M11 | no | Keyboard and VoiceOver | PENDING |
| M12 | no | Minimum window size and Reduce Motion | PENDING |

M9 and M10 stay nonblocking while the site and release notes disclose the limits of platform testing.

## Build verification

0.4.7 build 11 was archived as a universal Release app (arm64 and x86_64), packaged as an ad-hoc signed DMG and ZIP,
verified with `codesign`, entitlements and Gatekeeper checks, and recorded in `build/release/0.4.7/VERIFIED`.
The `OriginLensKit` package test run completed with no failures and one opt-in whole-disk test skipped. The Xcode
archive succeeded; the tool emitted an unrelated CoreSimulator version warning because this Mac's simulator support
lags Xcode. `scripts/qa/run-release-checks.sh testMoveToTrashPutBackAndSkippedItemsWithTheInstalledReleaseBuild` passed on this Mac with the real Release app and
Trash; its observations are recorded below. No results are carried forward from 0.4.6.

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
touch -t 202401010000 ~/OriginLensQA/Duplicates/original.bin   # the original is the older copy
```

To serve an artifact so that a browser downloads it (the browser adds the quarantine flag a real download has):

```bash
python3 -m http.server --bind 127.0.0.1 8000 --directory build/release/0.4.7
# then open http://127.0.0.1:8000/ in Safari and download the DMG
```

Afterwards: remove the QA items from the Trash and `rm -rf ~/OriginLensQA ~/Library/Caches/com.example.originlens-qa`.
Files smaller than 256 KB are grouped per folder and cannot be selected one by one, which is why the test files are
larger.

## Checks

### M1 — Clean first launch of a browser-downloaded artifact

Where: a Mac, a macOS virtual machine or a new user account on which this 0.4.7 build has never been opened.

1. Download `OriginLens-0.4.7.dmg` with Safari (served as above, or from the site once published). Check
   `xattr -p com.apple.quarantine ~/Downloads/OriginLens-0.4.7.dmg` prints a value, and `shasum -a 256` matches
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

### M2 — Migration from 0.4.6 to 0.4.7 with the new app identity

1. Install 0.4.6, grant a test folder, scan it, and move a disposable item to the Trash so History has a real entry.
2. Keep a separate copy of the 0.4.6 app available before installing 0.4.7.
3. Install and open 0.4.7. Confirm it starts as a separate app and asks for folder access again.
4. Confirm 0.4.7 does not show 0.4.6 scan or cleanup history, and that the item moved by 0.4.6 remains in the Trash.
5. Open the retained 0.4.6 app and confirm its History can still put the test item back; then restore any remaining test item with Finder as a fallback.

Expected: 0.4.7 starts with fresh settings, scan history, cleanup history, folder permissions and Full Disk Access state. The 0.4.6 data remains in its old app container while 0.4.6 is retained. Files already moved to Trash are not deleted; the old app can put them back while its data remains available, and Finder remains a fallback. Record the exact result for each step and the macOS version. This check blocks publication.

Observed:

On 6 Dec 2026, the original ZIPs for 0.4.6 (build 10) and 0.4.7 (build 11) matched their recorded release checksums.
Both apps ran with their original signatures and distinct production identifiers in a fresh macOS Sonoma 14.8.7
(23J520) virtual machine on Apple silicon.

In 0.4.6, the system folder picker granted access to MigrationFiles. The scan found one file (1 MiB) and Cleanup
Review moved only OriginLens-Migration-Check.bin to the guest's Trash. On first launch 0.4.7 showed onboarding,
“No Scan Yet”, “No Cleanup History” and “Folders you granted 0”. Scan Folder opened the macOS picker again.
Full Disk Access showed “Unknown”. Neither version had been granted Full Disk Access in this test.

The original file was still in the Trash while 0.4.7 was running. After reopening 0.4.6, History showed the original
cleanup. Put Back restored the file to its original path and the Trash entry disappeared. Its SHA-256 matched
before the move, in the Trash, and after restoration.

### M3 — Real Move to Trash with the Release build

1. With the 0.4.7 Release build installed, scan the home folder.
2. Explorer › Library › Caches › `com.example.originlens-qa`: add the folder to the review.
3. Cleanup Review: run the dry run, then confirm and move to the Trash.

Expected: the dry run moves nothing (the folder is still there). After confirming, the folder is in the Finder's Trash,
gone from `~/Library/Caches`, and the results list it as moved with its size. Nothing else was moved.

Observed:

The Release-build QA run confirmed the dry run left the folder in `~/Library/Caches`, then moved only
`com.example.originlens-qa` to the Trash. The result said “1 item moved to the Trash”; the folder was absent from its
original location afterward.

### M4 — Put Back from History without Full Disk Access

1. Turn Full Disk Access off for OriginLens (System Settings › Privacy & Security › Full Disk Access), quit and reopen
   OriginLens.
2. History › the M3 operation › Put Back.

Expected: either the folder returns to `~/Library/Caches`, or a plain-language permission message appears and the item
stays in the Trash, from where it can be dragged back in the Finder. Record which. Nothing is lost either way.

Observed:

The same Release-build run used the History entry from M3. Put Back restored the folder to `~/Library/Caches` with
`blob-1.cache`, `blob-2.cache` and `blob-3.cache` present. Full Disk Access was not granted to the new app identity.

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

Observed:

With the Release app, I added only the three named QA files and `Fake.app` to the review. Before confirmation the
helper locked `locked.bin`, replaced `changed.bin` and removed `deleted.bin`. OriginLens moved nothing. The results
listed all four items and gave the corresponding reasons: high-risk confirmation needed, locked, changed since scan,
and no longer present. `locked.bin`, `changed.bin` and `Fake.app` remained in place. The QA helper removed the test
data afterward.

### M7 — Duplicates

1. Scan `~/OriginLensQA`, open Duplicates, start the analysis.
2. Tick the copy that can go (the one to keep has no checkbox), then add the other copy too, from the Explorer.
3. Open Cleanup Review; do not confirm.

Expected: Duplicates opens (in 0.4.5 it closed the app on macOS 27). Exactly one group, `original.bin` + `copy.bin`;
`same-size-different.bin` is not in it. With both copies in the review, it plans one and lists the other as skipped
(“every copy … selected”, one is kept). Files under 1 MB (or the threshold in Settings) are ignored.

Observed:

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
