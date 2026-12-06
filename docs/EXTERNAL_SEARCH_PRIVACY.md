# Privacy-Preserving External Search

OriginLens scans, classifies and cleans up without any network connection. There is exactly one action that
can reach the internet, and only because the user asked for it: **Search community sources**, in the
inspector's "Why does OriginLens think this?" section.

## The guarantees

- **Nothing is sent during a scan.** Scanning, classification, suggestions, duplicates and cleanup never send
  a path, a file name, metadata or a result anywhere. The app has no network entitlement and contains no
  networking code (both are covered by tests).
- **User-initiated only.** The search exists behind a button, and the button opens a sheet rather than a browser.
- **You see what would be sent, before it is sent.** The exact search text is shown, and can be edited.
- **The text is generic.** Your user name, your folder names and your file names are removed first.
- **Nothing else leaves.** No file contents, no full path, no scan results, no identifiers, no telemetry.
- **Results change nothing.** OriginLens never reads the results and never adjusts a recommendation because of
  a search. Whatever you find is for you to weigh.
- **Nothing is retained.** OriginLens stores no search history and no results. The only record is the URL the
  browser opened, held in memory for the current session so the interface can show what it did.

## What the redaction does

`PathRedactor` turns a real path into a generic pattern:

| Component | Treatment |
| --- | --- |
| Home folder (`/Users/<you>`) | Replaced by `~` — your user name never appears |
| Structural macOS folders (`Library`, `Application Support`, `Caches`, `Containers`, `Developer`, …) | Kept: they say nothing about you |
| A folder named by an app (directly under `Application Support`, `Caches`, `Containers`, …), or a bundle identifier | Kept, shortened to the readable name — it names software, not a person |
| A folder you named (a project, a client, a topic) | Replaced by `<name>` |
| A file name | Replaced by `<file>.<extension>`; only the kind of file survives |
| UUIDs and long hexadecimal names | Replaced by `<id>` |
| Version-specific folder names (`17.4.1 (21E236)`) | Replaced by `<version>` |

The generic pattern is also what local feedback is stored under, so nothing personal is written to disk there either.

### Worked example

```
Local path:
/Users/username/Library/Application Support/SomeApp/Cache

Generic pattern:
~/Library/Application Support/SomeApp/Cache

Privacy-preserving query:
macOS SomeApp Application Support Cache safe to delete
```

Two more, from the tests:

```
/Users/username/Developer/AcmeBankingApp/node_modules
    → ~/Developer/<name>/node_modules
    → "macOS Developer node_modules safe to delete"          (the project name is gone)

/Users/username/Downloads/Contract-Jane-Doe-signed.pdf
    → ~/Downloads/<file>.pdf
    → "macOS Downloads pdf file safe to delete"              (the file name is gone)
```

## What the sheet shows

1. What will happen: the browser opens at `duckduckgo.com` with the text below; that text is all that is sent.
2. The search text, editable.
3. What was left out — one line per kind of removal ("Removed your user name.", "Removed a folder name that is
   yours, not the app's.", …), plus your real path and its generic form side by side.
4. Where to search: the web, or the same search narrowed to Stack Overflow, Apple's developer sites or Reddit.
   Every option goes through the same search engine; no site is contacted directly, and no API is used.
5. A reminder that a search result never changes what OriginLens recommends.

Only then, and only if you press **Open in Browser**, does anything leave this Mac. The search engine sees
what any web search shows it: your IP address and the words you searched for.

## Feedback

The thumbs up / thumbs down in the same section is stored **locally**, under the generic pattern, together with
the rule identifier, the category, the safety level and the month. It is never uploaded. "Share feedback with the
developer" is off by default; turning it on only enables an **Export** button, which writes a redacted file that
you can send yourself. Notes you type stay on this Mac even then, and the export contains no paths, no file
names and nothing that identifies you or this Mac.

Related tests: `PrivacyAndFeedbackTests` (query generation, redaction, export refusal without opt-in),
`CommunityKnowledgeAcceptanceTests` (no requests during a scan), and the UI test
`testCommunitySearchShowsAGenericQueryBeforeAnythingIsSent`.
