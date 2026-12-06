# Manual QA Checklist

The general checklist, for broad passes. Each release also has its own record, `docs/qa/QA-<version>.md`, with the
checks that gate publication: `scripts/release/publish-site.sh` refuses to publish while any blocking check there is
not PASS with what was observed written down; blocking checks cannot be waived.

Run on the latest macOS, and on macOS 14 (the deployment target) when a machine is available. Record the OS version, architecture and checks actually run. Use light and dark appearance. Use a test user account or a
disposable folder for cleanup checks; never test destructive flows on data you care about.

## Install and first launch

- [ ] DMG opens to its window: the app, an arrow to Applications and the first-launch note, all visible (also with
  the Finder's path bar and status bar turned on, and in Dark Mode); the volume shows the app's icon
- [ ] DMG opens; dragging to Applications works; first launch passes Gatekeeper without warnings (Developer ID builds)
- [ ] Ad-hoc build downloaded through a browser: the DMG opens with no Gatekeeper prompt; the app needs exactly one
      **Open Anyway** in System Settings › Privacy & Security
- [ ] Welcome screen offers the home folder and the whole disk (with its used and total size), shows the Full Disk
      Access status and a button to System Settings; **no support prompt** is shown
- [ ] After switching Full Disk Access on and choosing Quit & Reopen, the welcome screen says it is on
- [ ] “Skip for now” leads to an empty Overview with a “Scan Home Folder” action
- [ ] About window shows the version, links and the optional support card

## Permissions

- [ ] First scan of Home shows the access explanation sheet before the folder panel
- [ ] Cancelling the folder panel does not start a scan and leaves the app usable
- [ ] Granting Home persists across relaunches (no second prompt); Settings › Scanning lists and can revoke it
- [ ] Without Full Disk Access, Diagnostics lists privacy-protected locations and links to System Settings
- [ ] With Full Disk Access granted, Diagnostics shows “Granted”
- [ ] Other apps' containers are skipped by default and the note explains how to include them

## Scanning

- [ ] Progress shows current path, items, folders, space analyzed and live categories; UI stays responsive
- [ ] Cancel stops within a second; status says cancelled; partial results are browsable
- [ ] Quitting during a scan and relaunching shows the last results as interrupted/partial
- [ ] Scanning Downloads, a custom folder and an external volume works
- [ ] Scanning Macintosh HD measures close to the disk's used space (not ~13 GB); Diagnostics lists
      `/System/Volumes/Data` as “Already counted” and the system volumes as other volumes; nothing is “Disappeared
      during scan”; the Overview explains the unmeasured difference
- [ ] A folder with a symbolic link to another location does not count the link target
- [ ] Unreadable folders appear in Diagnostics with an explanation
- [ ] With an online-only cloud folder (iCloud Drive with Optimise Mac Storage, or OneDrive not running), the scan does
      not wait on it and Diagnostics lists it as “Online-only cloud folder”, not as a read error
- [ ] With Full Disk Access on, the “Protected by macOS privacy controls” group says the remaining folders are closed
      to every app

## Explorer and inspector

- [ ] Map blocks are proportional; names and sizes readable; category colors consistent
- [ ] Safety badge symbols visible; protected blocks have a double outline; high-risk blocks dashed
- [ ] Click selects, double-click / Return opens, Escape / ⌘↑ goes up, arrow keys move selection
- [ ] Breadcrumbs navigate; List view sorts by every column; double-click opens folders
- [ ] Search finds items by name and reveals them in context
- [ ] Inspector shows explanation, safety, confidence and risk descriptions, evidence, dates, metadata, related items
- [ ] “Why does OriginLens think this?” lists what was seen on disk, which app owns the item, the matching knowledge
      entry, its conditions, the sources with publishers and licences, and a plain-language uncertainty paragraph
- [ ] Evidence quality is shown with a symbol and words (not colour alone); community-informed results carry the
      community badge and the “not confirmed by official documentation” sentence
- [ ] A source link opens the documented page in the browser; only https links are offered
- [ ] An item with no knowledge entry says so instead of inventing an explanation
- [ ] Context menu: Why is this here?, Is it safe?, Show in Finder, Add to Review, Rescan, Exclude from Future Scans
- [ ] Excluded folder is skipped in the next scan and can be removed from Settings
- [ ] VoiceOver reads block name, size, category and safety; hover card does not interfere

## Community knowledge and external search

- [ ] Settings › Knowledge shows the active pack, its version, entry and source counts, and the attribution sheet
- [ ] Turning the knowledge base off removes the evidence section and leaves classifications unchanged otherwise
- [ ] “Search community sources” shows the generic query, the list of what was removed, and the real path next to it
- [ ] The query contains no user name, no project or file name, and no full path; editing it works
- [ ] “Open in Browser” opens a search at duckduckgo.com; cancelling sends nothing
- [ ] Nothing reaches the network during a scan (check with Little Snitch/Charles or `nettop` if available)
- [ ] Thumbs up/down stores feedback locally (“Saved on this Mac only”) and appears in Settings › Knowledge
- [ ] “Share feedback with the developer” is off after a fresh install; Export is disabled until it is turned on
- [ ] An exported feedback file contains generic patterns and verdicts only — no paths, file names or notes
- [ ] Installing a knowledge pack: an unsigned, tampered or older pack is refused with an explanation and the active pack
      keeps working; Diagnostics reports the reason
- [ ] “Use Built-in Knowledge” returns to the bundled pack

## Suggestions and duplicates

- [ ] Groups: Safe Cleanup, Review Recommended, Large but Important, Duplicates, Developer Artifacts, Unknown Items
- [ ] Sorting by size, risk, confidence, category and date works; group filters work
- [ ] No protected item, Trash item, preference file or keychain appears
- [ ] Recently modified items show the activity indicator and are not labelled Safe
- [ ] Duplicate analysis shows stages, can be cancelled, marks a suggested copy to keep, never selects all copies

## Uninstalling applications

- [ ] The Uninstall screen lists installed applications with their own icons; search filters by name and by bundle identifier
- [ ] The toolbar's inspector button appears in Explorer and Suggestions only
- [ ] Choosing an app shows the app bundle plus its data, each with size, what the folder holds, how it was matched and a safety level
- [ ] Only regenerable data (caches, saved state, logs, web data) is preselected; a name match is never preselected
- [ ] Settings and the app bundle are high risk and still need an individual confirmation in the review
- [ ] An app that is running is refused with an explanation; quitting it and pressing “Check Again” clears the refusal
- [ ] A macOS application (Safari, Mail, …) is refused outright
- [ ] A folder belonging to a *different* app with a similar name is not listed
- [ ] Protected items appear under “Found, but kept” with the reason
- [ ] “Add to Cleanup Review” moves the selection into the review; nothing is moved from the Uninstall screen itself

## Cleanup

- [ ] Review lists exact items, total, per-item explanation, risk summary and skipped items with reasons
- [ ] High-risk items require individual confirmation; protected items cannot be added
- [ ] “Move to Trash” is disabled until the confirmation checkbox is ticked
- [ ] Dry run moves nothing and reports what would happen
- [ ] Items land in the Trash (Finder Put Back works); results show moved, skipped and failed items
- [ ] Deleting an item in Finder between review and confirmation results in “skipped: no longer exists”
- [ ] Undo / Put Back restores items; restoring when the original path is occupied fails safely
- [ ] History lists operations and entries; relaunch preserves history
- [ ] Support card appears after a successful cleanup, is optional and opens the browser only

## Privacy, settings and links

- [ ] Little Snitch / network monitor shows no connections from the app during scan, cleanup and duplicates
- [ ] Settings › Privacy summary matches behaviour; “Delete Scan History” removes history but no files
- [ ] Help menu links, About links and Support link open the configured https URLs
- [ ] Placeholder `example.com` links are replaced in release builds

## Accessibility and appearance

- [ ] Full keyboard navigation through sidebar, lists, review and settings
- [ ] Reduce Motion disables the orbit animation and map transitions
- [ ] Increase Contrast and dark mode keep text and badges legible; risk is never communicated by color alone
- [ ] Larger text settings do not truncate critical explanations in the inspector and review

## Landing page

- [ ] Download button, checksum, version, size and release notes reflect `config.json`
- [ ] `/download` leads straight to the newest disk image
- [ ] Page works without JavaScript; no analytics or third-party requests (check the network panel)
- [ ] Privacy policy and support sections present; keyboard focus visible; passes an automated contrast check
