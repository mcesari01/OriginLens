# Knowledge Pipeline

Curation tooling for OriginLens's community-knowledge layer. It turns **sources a person actually read** and
**claims a person actually wrote** into a validated, versioned, signable knowledge pack.

This is a developer tool. It is not part of the app, it ships with no release, and it never touches the network:
sources are opened and read by a human, who records what they found.

```
Sources/registry.json ──▶ claims/*.json ──▶ entries/*.json ──▶ reviews/reviews.json
        │                      │                  │                    │
   adapters + terms      short original      structured entry     human sign-off
   + licence rules        summaries           + conditions        (hash-pinned)
        └──────────────────────┴──────────────────┴────────────────────┘
                                     │
                     validate ─▶ conflicts ─▶ build ─▶ regress ─▶ sign
                                     │
          OriginLensKit/Sources/OriginLensKnowledge/Resources/KnowledgePack.json
                              docs/SOURCE_ATTRIBUTION.md
```

## Requirements

Swift 6 toolchain (Xcode 16 or newer). The package depends on `../OriginLensKit` for the pack schema and the
validator, so the pipeline can never publish something the app would refuse.

## Commands

Run everything from this directory.

| Command | What it does |
| --- | --- |
| `swift run knowledge-pipeline validate` | Checks sources, claims, entries, reviews, platform terms, duplicates and conflicts |
| `swift run knowledge-pipeline build [--dry-run] [--version N]` | Builds the pack, bumps the version when the content changed, writes the attribution registry |
| `swift run knowledge-pipeline review <entry-key> --reviewer "<name>"` | Records a human review of the entry as it is written right now |
| `swift run knowledge-pipeline regress` | Runs `regression/cases.json` against the built pack, through the app's own provider |
| `swift run knowledge-pipeline attribution [--output <path>]` | Regenerates `docs/SOURCE_ATTRIBUTION.md` |
| `swift run knowledge-pipeline keygen --output <dir> [--key-id <id>]` | Creates an Ed25519 signing key (refuses to write inside the repository) |
| `swift run knowledge-pipeline sign --key <file> [--key-id <id>]` | Signs the built pack for distribution |
| `swift run knowledge-pipeline verify --pack <file> --keys <id:base64>` | Verifies a signed pack exactly the way the app does |
| `swift run knowledge-pipeline extract --source <key> --text <file>` | Lists candidate sentences from a page you saved locally, to help you write a claim (refused for link-only sources) |
| `swift test` | 16 unit tests, including a build of the curated inputs in this repository and the disabled-adapter policy |

## Input files

### `policy/platform-terms.json` — the terms gate

One record per platform: the terms URLs, who reviewed them, when, the decision
(`summariesAllowed`, `linkOnly`, `doNotUse`), whether the adapter is `enabled`, and the licence and attribution the
platform requires. A source is refused when its platform has no record, when the record is older than a year, when the
decision forbids the use, or when `"enabled": false`. This is how "review the current platform terms before ingesting
anything" is enforced rather than remembered.

**Reddit and Stack Exchange are disabled in this repository** (`"enabled": false`), pending a review of their terms. Nothing from either platform is cited in the pack, and the adapters refuse every source from
them until a maintainer reads the terms, records the review under their own name and flips the switch. The rules that
would then apply are already implemented and tested: Reddit is link-only (no content reused, ever), and Stack Exchange
sources must record their CC BY-SA licence and attribution.

### `Sources/registry.json` — what was read

```json
{
  "key": "homebrew-faq",
  "title": "Homebrew's FAQ, covering the download cache and automatic cleanup",
  "url": "https://docs.brew.sh/FAQ",
  "publisher": "Homebrew",
  "adapter": "openSourceDocumentation",
  "tier": "openSourceDocumentation",
  "retrievedAt": "2026-09-16",
  "attributionText": null,
  "licenseText": null,
  "usage": "summarized",
  "notes": "Gives ~/Library/Caches/Homebrew as the download cache."
}
```

The `title` is written by the curator, not copied from the page. The adapter decides which hosts and tiers are
allowed, whether attribution or a licence is mandatory, and whether the content may be summarized at all.
Identifiers in the pack are derived from the canonical URL, so rebuilding does not renumber anything.

### `claims/*.json` — what it says, in your words

```json
{
  "key": "npm-cache-is-self-healing",
  "statement": "npm describes this cache as self-healing and says the only reason to clear it is to get disk space back; packages are downloaded again when they are needed.",
  "stance": "supports",
  "sourceKeys": ["npm-cache-docs"],
  "reviewedBy": "your name",
  "reviewedAt": "2026-09-16"
}
```

Statements are capped at 400 characters, must not contain a quoted run longer than twelve words, and must name
at least one source. `stance` is `supports`, `qualifies` or `contradicts`; a contradicting claim forces the
entries that use it to be `disputed`, so the app can display the disagreement.

### `entries/*.json` — the statement about a pattern

Everything the app needs: the pattern, the category, the **content kind** (cache, applicationSupport, settings,
userData, mixed, …), the creator, regenerability, plain-language conditions, machine-checkable `requirements`,
the confidence, the maximum recommendation, and the versions it was verified for. See
`schema/knowledge-pack.schema.json` and `docs/KNOWLEDGE_SCHEMA.md`.

### `reviews/reviews.json` — the human gate

Written by `knowledge-pipeline review`. Each record pins the SHA-256 of the entry *and its claims*; edit either
afterwards and the build refuses the entry until it is reviewed again.

### `regression/cases.json` — what must keep being true

Sample paths with the entry they should match, the level the result must never be more permissive than, the
expected evidence tier and content kind. `regress` runs them through the real provider and the real safety guard.

## Rules the pipeline enforces

- Sources must be https, must belong to their adapter's hosts, and must carry a tier the adapter allows.
- `communityConsensus` and `modelInference` are computed by the app, never assigned to a single source.
- Stack Exchange sources must record a CC BY-SA licence and attribution. Reddit sources are forced to
  `linkOnly` and may never be summarized.
- An entry may not declare a recommendation more permissive than its evidence tier or its content kind allows
  (community-only entries stop at `reviewRequired`; settings and user data at `highRisk`).
- Entries that disagree about one pattern must all be marked `disputed`.
- Summaries stay short; quoted passages fail the build.
- Every entry needs a current human review, and the app's own validator has the last word.

## Signing and publishing

```bash
swift run knowledge-pipeline keygen --output ~/.originlens-keys --key-id knowledge   # once, outside the repo
swift run knowledge-pipeline build
swift run knowledge-pipeline regress
swift run knowledge-pipeline sign --key ~/.originlens-keys/knowledge.ed25519.key --key-id knowledge
```

`sign` writes `build/OriginLens-Knowledge-<version>.olknowledge` and prints the payload checksum. Put the public
descriptor (printed by `keygen`) into `ORIGINLENS_KNOWLEDGE_KEYS` in `Config/OriginLens.local.xcconfig`; builds
without a configured key refuse every pack, which is the safe default.

**Never commit a private key.** `keygen` refuses to write inside the repository, and `.gitignore` excludes
`*.ed25519.key`, `build/` and `.keys/`.

## Working on the curated pack

```bash
swift run knowledge-pipeline validate          # what is wrong right now
swift run knowledge-pipeline build --dry-run   # what would be published
swift run knowledge-pipeline review my-entry --reviewer "Your Name"
swift run knowledge-pipeline build && swift run knowledge-pipeline regress
swift test                                      # pipeline tests
cd ../OriginLensKit && swift test               # app-side knowledge tests, including the bundled pack
```
