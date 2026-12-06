# Community Source Usage Policy

OriginLens uses community knowledge as **evidence**, not as truth, and it does so without scraping,
copying or republishing anyone's content. This document is the rule set every curated entry has to satisfy.
It is enforced by code — the pipeline refuses sources that break it, and the app refuses packs that break it.

## Principles

1. **Facts, in our own words.** OriginLens stores structured facts and short original summaries written by a
   curator. It never stores the text of a page, an answer or a post.
2. **Always attributed.** Every entry names its sources: the link, the publisher, the retrieval date, the
   licence where there is one, and whether the content was summarized or only linked.
3. **Community evidence is labelled.** Official documentation and community reports are visually distinct in
   the inspector, and a conclusion that rests on community reports alone says so in words.
4. **No endorsement implied.** Listing a source does not suggest that Apple, Reddit, Stack Overflow, or any
   other publisher endorses, reviewed or supports OriginLens.
5. **No runtime access.** The app never contacts a source while scanning, classifying or cleaning up. There is
   no crawler, no API client and no background fetch anywhere in the codebase.
6. **A human reviewed the terms.** Before a platform's content may be used, someone has to read that platform's
   current terms and record the decision in `knowledge-pipeline/policy/platform-terms.json`. The record expires
   after a year, and the build fails without a current one.
7. **When in doubt, link only — or leave it out.** If a platform's terms or licence do not allow the use, the
   entry keeps at most a manually reviewed link, or it is replaced with a source that does allow it.

## Per-platform decisions

The platform rules are recorded in `knowledge-pipeline/policy/platform-terms.json` and enforced by
`SourceAdapter`. Enabled platforms have a recorded review. Reddit and Stack Exchange remain disabled.

| Platform | Decision | Why | Extra requirements |
| --- | --- | --- | --- |
| Apple documentation and support (`developer.apple.com`, `support.apple.com`) | Summaries allowed | Facts about where macOS stores data; summarized in our own words, linked to Apple's page | Publisher recorded as Apple |
| Apple Developer Forums | Summaries allowed, treated as **community** evidence | Threads are written by developers, not by Apple | Attribution text required; described in our own words |
| Vendor documentation (JetBrains, Microsoft, Docker, …) | Summaries allowed | The owner describing its own product | Publisher and link recorded |
| Open-source project documentation (Homebrew, npm, pip, Gradle, CocoaPods, Electron, …) | Summaries allowed | Project documentation about its own files | Licence recorded where the project states one |
| GitHub / Chromium source documentation | Summaries allowed | Project documentation and maintainer statements | Attribution text required |
| Stack Exchange (Stack Overflow, Ask Different, Super User, …) | **Adapter disabled in v1.** When enabled: summaries allowed **with licence and attribution recorded** | Contributions are published under Creative Commons Attribution-ShareAlike (CC BY-SA 4.0 for contributions since May 2018; earlier ones under the licence in force at the time). OriginLens does not reproduce answers — it links, attributes and writes its own summary of the facts | `licenseText` must name CC BY-SA; `attributionText` required; the entry must be marked as community evidence |
| Reddit | **Adapter disabled in v1.** When enabled: link only | Reddit's developer and data API terms restrict commercial use of Reddit data and its use for model training without Reddit's agreement, and require stored content to follow user deletions. A static, offline pack cannot honour deletions, so no Reddit content is ingested at all | `usage` must be `linkOnly`; `attributionText` required; no API use, no scraping |

### What "link only" means in practice

- The curator may read a discussion in a browser, the way anyone can.
- OriginLens may store the URL, the publisher, and a neutral description **written by the curator** ("a
  discussion about deleting X").
- OriginLens may **not** store the post text, the title as written by its author, quotations, or a summary
  that only exists because of that content: the claim itself has to be supported by a source whose terms allow it.
- The pipeline enforces this: a Reddit source is forced to `linkOnly`, and `knowledge-pipeline extract` refuses
  to process a saved page for a link-only source.

## What never happens

- No scraping, crawling, bulk download, or API access — at build time or at runtime.
- No raw corpus of forum content is bundled in the app; the pack holds facts and links only.
- Community content is never used as training data for a general-purpose model. Machine learning may only be
  used to *match* an item to an existing, human-reviewed entry, and can never invent a "safe to delete".
- No long excerpts: summaries are capped at 400 characters, conditions at 240, and a quoted run longer than
  twelve words fails validation.
- Nothing about a user's files is sent to a source, ever — see `EXTERNAL_SEARCH_PRIVACY.md` for the one
  user-initiated exception, which sends a generic phrase to a search engine and nothing else.

## How evidence is graded

See `KNOWLEDGE_LAYER.md` for the full rules. In short: community evidence can explain, can warn, and can make
OriginLens more cautious — it can never make something look safer, and on its own it never gets past
*Review required*.

## Adding a source

1. Read the page, and read the platform's current terms if the platform is new.
2. Record the terms review in `policy/platform-terms.json` (reviewer, date, decision).
3. Add the source to `Sources/registry.json` with your own title, the publisher, the tier, the retrieval date,
   and the attribution and licence the platform requires.
4. Write the fact as a claim in `claims/*.json`, in your own words.
5. Attach the claim to an entry, then `knowledge-pipeline review <entry-key> --reviewer "<your name>"`.
6. `knowledge-pipeline validate && knowledge-pipeline build && knowledge-pipeline regress`.

## Status of this review

The enabled platform records, claims and entries have a recorded review dated 2026-09-27. Sources from platforms
whose terms could not be verified remain disabled.

- No entry cites a Reddit or Stack Exchange source.
- Both adapters are **disabled** (`"enabled": false`): `SourceAdapter` refuses every source from a disabled platform,
  so one cannot be added by accident. Tests cover this
  (`testADisabledAdapterRefusesEverySourceFromThatPlatform`, `testTheShippedPolicyKeepsRedditAndStackExchangeDisabled`).
- Nothing from either platform is scraped, copied, ingested or used as training data.
- Neither platform is presented as a source of OriginLens's knowledge. (“Search Reddit” / “Search Stack Overflow” in the
  inspector are ordinary web searches the user starts and confirms; they send a generic phrase to a search engine and
  bring back nothing into the app.)

Before any of that changes, a maintainer must read the current terms, record the review under their own name, flip
`enabled` to `true`, and re-run `knowledge-pipeline review` for every affected entry. The Reddit and Stack Exchange
records remain marked as unverified until then; the 2026-09-27 review covered enabled platforms only.
