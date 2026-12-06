# Changelog

Written by hand. `scripts/release/release-notes.sh` copies the section for the version being released into the
generated release notes, so what users read is what is written here.

## 0.4.7

- Release checks ran on macOS 27 with Apple silicon. The 0.4.6 to 0.4.7 migration also passed in a macOS Sonoma 14.8.7 virtual machine on Apple silicon. Intel Macs and other macOS versions remain unverified.

- Use a neutral macOS app identifier. macOS treats this as a new app: scan history, cleanup history, saved settings,
  folder permissions and Full Disk Access do not transfer from 0.4.6. Before moving to 0.4.7, restore any pending
  cleanups from 0.4.6 or keep that version available; files already moved to the Trash remain there and can still be
  restored with Finder. Grant folder access again in 0.4.7.

## 0.4.6

- **Duplicates no longer closes OriginLens.** On macOS 27 (and possibly 26), opening Duplicates made the app quit: the
  page's text kept asking the window to lay it out again, until macOS stopped the app. The notice in Uninstall about
  access to the home folder had the same pattern and is fixed as well.
- **One copy of a duplicate is always kept, however the copies were chosen.** The rule covered only copies ticked in
  Duplicates: a copy added from the Explorer or the suggestions, or inside a folder added to the review, was not
  recognised as a copy, so every copy could be moved to the Trash. Now the review keeps one and lists it as skipped.
- **A search result opens wherever you click on its row**, not only on its icon or name. The same for the inspector's
  related items.
- After a cleanup or a dry run of a single item, OriginLens says “1 item”, not “1 items”.

## 0.4.5

**Public beta.** OriginLens has an ad-hoc signature, not an Apple Developer ID, and is not notarized by Apple: macOS
asks you to choose Open Anyway (an administrator may need to confirm), again after each update, and Full Disk Access
may need to be granted again after an update. It is intended for macOS 14 Sonoma or later on Apple silicon and Intel,
but has been tested only on macOS 27 with Apple silicon so far: macOS 14 to 26 and Intel Macs are not verified.

- **Exactly what is read, in the same words everywhere.** The macOS permission prompts said file contents are never
  read, which is not true while the optional duplicate analysis runs. The prompts, the first screen, Settings and
  the website now say it the same way: scanning reads metadata only — names, sizes, dates and types; file contents
  are read only if you run the optional duplicate analysis, and only on your Mac.
- **Delete Scan History and Cached Data tells you what you lose, and whether it worked.** Before anything is
  erased it says that OriginLens can then no longer put back items from earlier cleanups (they stay in the Trash,
  where you can still drag them out). A failure is shown instead of being reported as success, the button waits
  while a scan, cleanup or duplicate analysis is running, and the deleted records no longer linger in the
  database's write-ahead log. Your files are never touched by it.
- **The disk image shows what to do.** It opens to a window with an arrow from OriginLens to Applications and a
  note on the first launch: where to choose Open Anyway.
- **originlens.pages.dev/download always leads to the newest version**, and the app's download link now points
  there instead of at one version's file, which a later release removes.
- **No more blocks too small to see.** On the storage map, items whose block would be too small to read or click
  are grouped into one “… more items” block. Clicking it lists them — name, size, safety — and each opens in the
  inspector; **Show in List** switches to the full list. The block that gathers items beyond the map's limit of 120
  works the same way; before, clicking it did nothing.
- Paths inside your home folder are shown as `~/…` (cleanup review, suggestions, inspector, uninstaller, duplicates,
  Diagnostics), so the part that matters is not cut off.
- Plainer counts: “1 independent source”, “within the last 2 days” instead of “sources” and “day(s)”.

## 0.4.4

- **Support development opens OriginLens's page on Ko-fi.** The card after a completed scan, the Help menu, About
  and Settings offer it; it stays optional and unlocks nothing. The website links to the same page without loading
  anything from Ko-fi.

## 0.4.3

- **Contact & Help works.** In the Help menu, About and Settings it opens the website's new contact page, which
  gives the address to write to: csrworksapp@gmail.com. The “Support development” card stays hidden until there
  is a page for it.

## 0.4.2

**The first version you can download from the website.**

- **The links lead to the website.** Release notes, the privacy policy and the website open
  `originlens.pages.dev`, and the About window no longer reports an unconfigured build.
- **No support or contact link until there is one.** Both are hidden — in the Help menu, About, Settings and the
  card after a scan — instead of opening a placeholder section of the website.
- The website answers an unknown address with a real “Page not found”.

## 0.4.1

- **App icons in the uninstaller.** The list of applications and the app you select show the app's own icon.
- **The inspector button only where there is an inspector.** It appears in Explorer and Suggestions; on the
  other screens it was there but opened nothing.
- **Online-only cloud folders are left closed.** Folders of iCloud Drive, OneDrive, Dropbox and similar services
  whose contents are not on this Mac are no longer opened: that made the service download the list of what they
  hold, and it timed out — reported as read errors — when the service was not running. Diagnostics lists them
  as online-only; they take almost no space here.
- **Protected folders, explained accurately.** Diagnostics no longer suggests that Full Disk Access opens every
  protected folder. With it on, what is still refused is kept by macOS for its own services and closed to every
  app.

## 0.4.0

**Scan the whole Mac.**

- **Macintosh HD is scanned in full.** macOS splits the startup disk into a read-only system volume and a data
  volume, joined by firmlinks — `/Users`, `/Applications`, `/Library`, `/private` and a few more. OriginLens used
  to stop at those links, so a scan of Macintosh HD measured only the system's 13 GB. It now follows them, counts
  the data volume once, and still stays out of external disks, disk images and the volumes macOS keeps for itself.
- **Clear boundaries.** A volume that is not entered is listed as such in Diagnostics, no longer as a folder that
  “disappeared during the scan”. After a scan of the whole disk, the Overview says how much of the used space was
  not measured, and why.
- **A new first screen.** Two choices — your home folder, or the whole Mac with how full its disk is — then
  whether Full Disk Access is on and the button that opens the right page of System Settings. Other locations are
  one menu away. The whole disk is also in the toolbar's scan menu.
- **Full Disk Access is checked again when you come back** from System Settings, and is no longer reported as
  “not granted” before any folder has been granted.

**Installing:** the disk image is no longer signed ad-hoc, so macOS opens it without asking; only the app needs
**Open Anyway**, once.

## 0.3.0

**Shorter to read, same safety.** Every screen where you decide something now shows the decision first and
keeps the reasoning one click away. Nothing was removed — only moved.

- **The inspector leads with the decision.** The safety label and the size come first, then one sentence
  saying what the item is, then what actually happens if you remove it (“Safari rebuilds it when it needs it
  again, so the next launch may be slower”), then **Add to Review**. The reasoning, the sources, the path, the
  confidence and risk figures and the rule behind the verdict are under **Why?** and **Show details**.
- **Protected items say why, and nothing else.** They show the reason and “OriginLens will not offer it for
  removal”, without confidence or risk percentages for a decision that is not being made.
- **Evidence is summarized.** Three observations are shown; **Show all** reveals the rest.
- **Lists are lists again.** Suggestions and Cleanup Review rows show the item, its size and its safety label,
  plus a warning only when it changes what you should do (for example, an app that is still using the
  folder). Rows in Suggestions show that they open.
- **The uninstaller is easier to scan.** One line per item, with a badge that separates an exact match on the
  app's identifier from a match on its name only. The explanation is under **Show details**.
- **Onboarding starts faster.** The scan button is at the top; the explanations are one click away.
- **Plainer words.** “Knowledge base”, “knowledge pack”, “entry” and “provider” no longer appear in the main
  interface; settings describe the same things in everyday language.
- **Less clutter.** The inspector column only appears on screens where there is something to inspect.

**Fixed:** opening History after a cleanup could close the app.

## 0.2.0

**Uninstall an app together with what it left behind.**

- **New Uninstall section.** It lists the applications installed on this Mac and, for the one you choose, shows the app
  bundle plus the data it left in your Library — caches, application support, containers, shared containers, settings,
  saved window state, web data, cookies, logs, application scripts, login items and autosave information. Every item
  carries its size, what that kind of folder holds, how it was matched and the same safety level, explanation and
  sources as anywhere else in OriginLens.
- **Matching is literal, never a guess.** An item counts as an app's only when its name *is* the app's bundle
  identifier (`com.vendor.App`, or `com.vendor.App.plist`, `.savedState`, `.binarycookies`), when a shared container
  carries that identifier (`TEAMID.com.vendor.App`), or when a folder is named *exactly* like the app. There is no
  substring or prefix guessing: `com.vendor.App-helper` belongs to something else and is never offered. A match on the
  app's name is an inference, is labelled as one, and is never selected for you.
- **A deliberately narrow search.** Only a fixed list of Library folders is examined, plus the application bundle
  itself. Documents, Desktop, Downloads and the rest of your home folder are out of scope for an uninstaller, so
  nothing there can be offered by mistake.
- **Protected items are shown, not hidden.** Anything the protected-path policy refuses — keychains, credentials,
  system locations — is listed under **Found, but kept**, with the reason it was kept.
- **Settings and the app itself need an individual confirmation.** Removing preferences resets an app, and removing an
  app is not routine, so both come out as high risk and must be confirmed one by one in the review. Only clearly
  regenerable data (caches, saved state, logs, web data) is preselected.
- **A running application is refused until you quit it.** Removing an app's data while it is open can lose unsaved work
  and make the app write it all straight back. The items are still listed, so you can see what quitting will allow, and
  **Check Again** re-reads the state once you have.
- **Nothing is removed from the Uninstall screen.** What you select is handed to the ordinary cleanup review, which has
  not changed: a dry run that moves nothing, an explicit confirmation, a move to the **Trash** (never a delete), a
  write-ahead journal, and **Put Back** / undo afterwards.

macOS's own applications are refused outright, and an app installed in a protected location is refused with the reason.

## 0.1.0

First public release.

- Fast, cancellable scanning of the home folder, individual folders and volumes, with live results.
- Deterministic classification of caches, logs, crash reports, browser data, developer artifacts, installers, archives,
  virtual machines, media and personal data.
- Plain-language explanations with safety level, confidence, risk score and evidence for every item.
- Layered storage map, sortable list, search and a detail inspector.
- Cleanup review with dry run, explicit confirmation, Trash-only removal, operation history and Put Back.
- Opt-in duplicate detection using size grouping and SHA-256 fingerprints.
- Offline community-knowledge layer: curated entries with sources, evidence tiers and conflict handling.
