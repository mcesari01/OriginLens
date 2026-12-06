# Privacy and Security Notes

OriginLens handles one of the most sensitive things on a Mac: the names and locations of a person's files, and the
ability to remove them. This document records what the app does with that data and the security decisions behind the
implementation.

## Privacy summary (also shown in the app and on the landing page)

| Question | Answer |
| --- | --- |
| What is scanned? | Only folders or volumes the user selects. For each item: name, location, size, allocated size, dates, type, ownership, flags, link count and extended-attribute names. |
| Are file contents read? | Not during scans: scanning reads metadata only — names, sizes, dates and types. File contents are read only if the user runs the optional duplicate analysis, and only on this Mac (to compute SHA-256 fingerprints). Files stored only in iCloud are skipped so nothing is downloaded. The macOS permission prompts, the first screen, Settings, the website and the privacy policy use this same wording. |
| What stays on the device? | Everything: scan results, the cleanup journal and cached fingerprints in the app's container (`~/Library/Containers/<bundle id>/Data/Library/Application Support/OriginLens/OriginLens.sqlite`) and preferences. |
| Network access? | None. The app has no network entitlement. Links (website, release notes, support, knowledge sources) open in the default browser. |
| What does the uninstaller read? | The `Info.plist` of installed applications (identifier, name, version) and the names, sizes and dates of items in a fixed list of Library folders. It launches nothing, opens no application, and reads no file contents. |
| Where do the explanations come from? | Built-in rules plus a knowledge pack that ships inside the app — a file, never a download. It holds structured facts, short summaries written by OriginLens, and links; no copied page content. |
| Does anything reach Reddit, Stack Overflow or a search engine? | Never while scanning. Only if the user presses “Search community sources”, confirms the generic search text shown to them, and opens it in their browser. |
| What does that search send? | The text on screen and nothing else: no path, no file name, no file contents, no scan results. The user name, folder names and file names are removed first. |
| What happens to feedback on an explanation? | It stays on this Mac, stored under a generic pattern with no path. Sharing is off by default and, when turned on, only enables exporting a redacted file the user sends themselves. |
| Accounts, telemetry, ads? | None. |
| Optional ML? | Off. A local-model integration point exists without a bundled model; remote classification is not implemented and would require explicit consent. Heuristic rules always decide safety. |
| Support provider | The app sends nothing to the support page. The support provider's own policy applies to anything the user enters there. |
| Deleting local data | Settings › Privacy › Delete Scan History and Cached Data, after a confirmation that says OriginLens can then no longer put back items from earlier cleanups. It deletes scan results, the cleanup journal and cached fingerprints, then checkpoints and truncates the SQLite write-ahead log so no copy of them is left in it; a failure is shown, never reported as success. It never touches the user's files. Feedback and folder permissions are removed in Settings › Knowledge and Settings › Scanning. |

## Threat model

Assets: the user's files (integrity and availability), the file inventory (confidentiality), and trust in
recommendations.

| Threat | Mitigation |
| --- | --- |
| Removing something important by mistake | Conservative safety model; `ProtectedPathPolicy` enforced in classification, planning and immediately before every move; unknown items require review; high-risk items need per-item confirmation; explicit review and confirmation; Trash only; write-ahead journal and Put Back. |
| A folder is swapped for a symbolic link between scan and cleanup (TOCTOU) | Scanner opens directories with `O_NOFOLLOW` and verifies device/inode against the listing; planner re-checks every path component for links, the item's inode against the scan, and existence right before `trashItem`. |
| Scanning outside the chosen scope | Symbolic links are never followed; other mounted volumes are not entered by default; exclusions honoured; sandbox limits access to user-selected folders; scope checks in the planner. |
| Unreadable items during cleanup | Permission errors are reported as “cannot read” (never as “missing”); such items are skipped because their identity cannot be verified. |
| Credentials or keys exposed or removed | Credential names/extensions and folders (`.ssh`, `.aws`, `.gnupg`, keychains, `.env`, `*.pem`, …) are protected wherever they are; folders containing them are escalated to review; paths are redacted in logs. |
| Leaking the file inventory | No network entitlement; no telemetry; logs redact paths by default; diagnostics summary copies counts only; database in the app container. |
| Reading cloud placeholders triggers downloads | Dataless files are flagged during the scan and never opened by duplicate analysis. |
| Mis-configured build turns links into launchers | `ExternalLinkPolicy` accepts only `https` URLs with a host and without credentials; unexpanded build variables are rejected. |
| Tampered distribution | Code signature (ad-hoc on the free path, Developer ID when configured), Hardened Runtime, App Sandbox and published SHA-256 checksums; notarization and stapled tickets only on the Developer ID path. No self-updater that downloads and executes code. |
| A tampered or hostile knowledge pack | Installed packs must be Ed25519-signed by a key the build trusts, are validated before use, and can never loosen a classification (`SafetyGuard.constrainRefinement`). A build with no configured key installs nothing. A failed install leaves the working pack in place. |
| Wrong or outdated knowledge | Every entry carries its sources, its last verification date and the versions it was checked against; stale or version-mismatched entries lower confidence and say so. Disagreements are displayed, not resolved silently. |
| A community claim used to justify a deletion | Community evidence alone never gets past “Review required”, never produces “safe to delete”, and never overrides a protected path — enforced in the pack validator, in the provider and again in the safety guard. |
| Leaking a path through an external search | The search text is built by `PathRedactor` (user name, project names, file names, identifiers removed), shown and editable before anything is sent, and only opens on confirmation. |
| Privilege escalation | No administrator prompts, helper tools, `sudo`, `rm` or shell commands. |

## Security decisions

1. **Sandboxed by default.** Entitlements: `app-sandbox`, `files.user-selected.read-write`, `files.bookmarks.app-scope`.
   Write access is needed only to move items to the Trash. No network client/server entitlements.
2. **Explain before asking.** Folder access is requested only when a scan needs it, after a sheet explaining why; grants are
   stored as security-scoped bookmarks and can be revoked in Settings.
3. **Full Disk Access is optional.** It is detected (never required) by attempting to open a protected folder without
   reading it, inside a folder the user granted; without such a folder the status is reported as unknown.
4. **Other apps' containers skipped by default,** avoiding surprise consent prompts; the user can opt in.
5. **Hard protections are code, not configuration.** `ProtectedPathPolicy` is separate from the extensible rule catalog so
   a rule or model can never relax it. Protected roots include `/System`, `/private`, `/usr`, `/bin`, `/sbin`, `/var`,
   `/etc`, `/tmp`, `/Library`, `/opt`, the home folder itself and structural folders, keychains and credentials, other
   users and volume roots.
6. **Deny by default for unknowns.** `SafetyLevel.unknown` is stricter than `reviewRequired`; unknown items are never
   labelled removable.
7. **Assistive providers can only tighten.** `SafetyGuard.merge` takes the stricter safety and less permissive action.
   `ClassificationResult` clamps actions to the safety level at construction.
8. **No permanent deletion API.** `TrashService` only moves to the Trash and restores. On volumes without a Trash the
   move fails and the item stays in place.
9. **Write-ahead journal.** Every item is journaled before it is moved; if journaling fails, nothing is moved.
   Interrupted operations are reconciled at launch (`needsVerification` when the outcome cannot be proven).
10. **Crash-consistent persistence.** SQLite WAL with one transaction per batch; interrupted scans restore as partial.
11. **Logging hygiene.** `OriginLensLog.describe` keeps two path components (`~/Library/Caches/…(+3)`) unless diagnostic
    path logging is enabled by the user. Errors use `privacy: .public` only for non-identifying text.
12. **Bounded resource use.** Issue samples are capped per kind; small files are grouped; duplicate hashing uses bounded
    concurrency and `F_NOCACHE`.
13. **UI-test mode is isolated and Debug-only.** It uses a synthetic fixture in the app's temporary directory, in-memory
    storage, a simulated Trash and a recording link opener. If the fixture cannot be created the app terminates rather
    than falling back to the real home folder and Trash. Launch arguments are ignored in Release builds, and the snapshot
    automation is compiled out of them.
14. **Supply chain.** No third-party dependencies. Release scripts never embed secrets; notarization credentials live in
    the keychain (`notarytool store-credentials`).
15. **Updates.** No automatic updater ships. “Check for Updates” opens the release notes page. A future updater must
    verify signed update feeds (for example Sparkle with EdDSA signatures) and the Developer ID signature of the
    downloaded app before replacing anything.

## The knowledge layer

The community-knowledge layer adds explanations and sources to classifications. Its security properties:

- **Local and offline.** Packs are files (bundled, or installed by the user from a signed file). No downloader exists;
  `DisabledKnowledgePackUpdateSource` is the only implementation of the update interface.
- **Signed and validated.** `KnowledgePackSignature` verifies an Ed25519 signature over a domain-separated payload
  against the keys in `ORIGINLENS_KNOWLEDGE_KEYS`; `KnowledgePackValidator` then checks format, attribution, licences,
  https links, claim ceilings and contradictions. Anything that fails is refused, and Diagnostics says why.
- **Never authoritative.** Knowledge can explain, warn, lower confidence and ask for review. It can never loosen a
  result, and protected paths are untouchable.
- **No ingested content.** The pack holds facts and links, not copied text; see `COMMUNITY_SOURCE_POLICY.md`.
- **Feedback is local.** Stored under a redacted pattern, off-device only if the user opts in and exports it themselves.

See [KNOWLEDGE_LAYER.md](KNOWLEDGE_LAYER.md) and [EXTERNAL_SEARCH_PRIVACY.md](EXTERNAL_SEARCH_PRIVACY.md).

## Reporting security issues

Replace this section with the publisher's security contact (for example `https://example.com/security`) before release.
