# The Community Knowledge Layer

Finding a large folder is easy. The hard part is the question that follows:

> I found this file, but I do not know what created it, what it is used for, and whether deleting it
> could cause problems.

Answering that usually means searching the web, reading three forum threads and guessing. The knowledge
layer moves that work into OriginLens — with the sources kept, the evidence graded, and the uncertainty
stated out loud.

It never makes anything look safer. The deterministic rules in `OriginLensClassification` remain the
authoritative safety layer; knowledge explains, warns, and can ask for review.

## What it is

| Piece | Where | What it does |
| --- | --- | --- |
| Models (`EvidenceTier`, `SourceReference`, `KnowledgeEntry`, `KnowledgeAssessment`) | `OriginLensCore/Knowledge` | Structured knowledge and the evidence behind it |
| Pack format, validation, signature, loading, installing | `OriginLensKnowledge/Pack` | A versioned JSON pack, verified before it is used |
| `KnowledgeBaseClassificationProvider` | `OriginLensKnowledge/Provider` | Matches an item against entries and folds the result in |
| `KnowledgeConflictResolver`, `KnowledgeConfidence` | `OriginLensKnowledge/Provider` | Disagreement handling and confidence arithmetic |
| `PathRedactor`, `CommunitySearchQueryBuilder` | `OriginLensKnowledge/Privacy` | Generic patterns for search and for local feedback |
| `SafetyGuard.constrainRefinement` | `OriginLensClassification` | Re-applies the safety invariants to whatever a refiner returns |
| Curation | `/knowledge-pipeline` | Sources, claims, review, conflicts, pack generation, signing |

## Where it runs

Classification happens in two stages, with the knowledge phase third:

1. **Stage 1 — rules.** Every scanned item gets an 8-byte `CompactClassification` from `RuleCatalog`.
2. **Stage 2 — explanation.** For inspected items and cleanup candidates, `ClassificationEngine.explain`
   builds the full result from rules, dates, markers, running apps and download metadata.
3. **Community knowledge phase.** `NodeContextBuilder.explain` hands that result to the knowledge
   provider, then passes the refined result through `SafetyGuard.constrainRefinement` before anyone sees it.

The guard is the important part: even a faulty or hostile refiner cannot loosen a result.

```
rules ──▶ stage 2 explanation ──▶ knowledge phase ──▶ SafetyGuard.constrainRefinement ──▶ UI / suggestions
                                     (may tighten)        (enforces the invariants)
```

## Evidence tiers

```swift
enum EvidenceTier { officialDocumentation, vendorDocumentation, openSourceDocumentation,
                    communityConsensus, singleCommunityReport, modelInference }
```

Priority, strongest first:

1. **Apple and operating-system documentation** — `officialDocumentation`
2. **Documentation from the app or tool owner** — `vendorDocumentation`
3. **Open-source project documentation or a maintainer's statement** — `openSourceDocumentation`
4. **Several independent community sources that agree** — `communityConsensus`
5. **A single community source** — `singleCommunityReport`
6. **OriginLens's own inference, no source cited** — `modelInference`

A *source* carries one of the first three tiers or `singleCommunityReport`. `communityConsensus` is
computed by the app: an entry reaches it when at least two independent community discussions back it
(two links to the same page count once — canonical URL, ignoring query and fragment). `modelInference`
is what a result carries when nothing but OriginLens's built-in rules produced it.

Rules for what a tier may support:

- Community evidence, on its own, can never support anything more permissive than **Review required**.
  This is enforced three times: when a pack is validated, when the assessment is computed, and in the guard.
- Knowledge never produces **Safe** by itself. The only route to "safe to remove" is the deterministic
  rule set (stale, regenerable, owner idle), which is curated in code and covered by its own tests.
- Every result that used community reports says so, in the explanation and in the inspector.

## What an entry says

An entry is one curated statement about a pattern. Beyond the fields the specification requires, entries
carry a `contentKind`, because "is this a cache?" is the question that actually decides how careful
OriginLens has to be:

| Content kind | Meaning | Most permissive level an entry may declare |
| --- | --- | --- |
| `cache`, `temporaryData`, `generatedOutput`, `logs` | Regenerable | `safe` |
| `applicationSupport` | App state, possibly irreplaceable | `reviewRequired` |
| `mixed` | Disposable and important data side by side | `reviewRequired` |
| `settings` | Preferences; removal resets the app | `highRisk` |
| `userData` | Created by you, or not downloadable again | `highRisk` |

`requirements` are the machine-checkable half of the safety conditions: "the owning app is not running",
"nothing inside changed for N days", "no databases inside", "no repository inside", "nothing that looks
like credentials". When a requirement does not hold, the entry's description is treated as not fitting
this item — which is how a folder called `Cache` that is full of databases ends up at *Review required*.

## How a result is put together

For the matched entries, the provider computes:

- **The ceiling** — how careful OriginLens has to be. Settings, user data and mixed folders are never
  disposable; unmet requirements, disputed entries and disagreements each add their own floor.
- **The confidence** — the curator's confidence, weighted by tier, reduced when the entry is stale, when
  it was not verified for the versions in use, or when a local requirement fails.
- **The evidence** — knowledge entries, source counts, verification dates, version notes, unmet conditions.
- **The narrative** — a headline, an uncertainty paragraph, and notes, assembled from structured fields.

Then:

| Situation | Result |
| --- | --- |
| Path is protected | Unchanged. Protected stays protected; knowledge only adds context |
| Rules recognized the item | Rule's level, unless knowledge is stricter; sources and explanation added |
| Rules did not recognize the item | Named by knowledge, at **Review required** or stricter — never below |
| Knowledge and rules disagree | Conflict shown, confidence down, risk up, **Review required** or **Unknown** |
| Entries disagree with each other | Both claims shown, result **Unknown** |
| Knowledge agrees but is community-only | Rule keeps deciding; the result is labelled as community-informed |

### Conflict rules

1. Disagreement is always displayed — both claims, with their publishers and tiers. It is never resolved silently.
2. A disagreement about *what something is* (disposable vs. something you would miss) ends at **Unknown**.
3. A restriction backed by documentation applies as written (a documented "this is user data" wins over a
   generic cache rule). A restriction that rests on community reports, on a stale entry, or on an entry that
   was not verified for the version in use, can raise the result to **Unknown** but cannot claim **High risk** alone.
4. Conflicts multiply confidence by 0.6 and add to the risk score.
5. Your own feedback ("this explanation is wrong") is treated as a conflict: review is required, confidence
   drops, and a line appears in the evidence. It never changes a rule.

## Packs

A pack is a JSON file (`knowledge-pipeline/schema/knowledge-pack.schema.json`). One ships inside the app
at `OriginLensKnowledge/Resources/KnowledgePack.json`; the app also accepts a signed pack the user installs.

- **Versioning.** `version` is monotonic. The active pack is the installed one when its version is higher
  than the bundled one; after an app update, a newer bundled pack wins automatically.
- **Signing.** Installed packs are Ed25519 envelopes (`KnowledgePackEnvelope`), verified against the keys
  in `ORIGINLENS_KNOWLEDGE_KEYS`. A build with no configured key installs nothing at all.
- **Validation.** Format version, attribution, licences, https links, claim ceilings, duplicate ids,
  future dates, draft entries and contradictions are all checked — in the pipeline, at install time and at load time.
- **Failure is safe.** An unreadable, unsigned, tampered, older or invalid pack is refused and the pack in
  use keeps working; the reason appears in Diagnostics.

### Which platforms may be used

`knowledge-pipeline/policy/platform-terms.json` records, per platform, the terms URLs, who reviewed them and when, the
decision (`summariesAllowed`, `linkOnly`, `doNotUse`) and whether the adapter is `enabled`. A source is refused when its
platform has no record, when the record is older than a year, when the decision forbids the use, or when the adapter is
disabled. **Reddit and Stack Exchange are disabled in version 1** pending terms review. Nothing from either platform is cited, and the rules that would apply (Reddit link-only; Stack Exchange with
CC BY-SA licence and attribution) stay enforced in code for when a maintainer confirms them.

### Offline behaviour

- The app has no network entitlement (`App/OriginLens/OriginLens.entitlements`) and contains no networking code;
  a test walks `OriginLensKit/Sources` to prove it.
- Scanning, classification, suggestions, cleanup and the knowledge layer work with no network at all.
- Knowledge packs are files. There is no downloader: `DisabledKnowledgePackUpdateSource` is the only
  implementation, and it reports that OriginLens does not download packs.
- The only thing that ever reaches the network is a community search the user confirms, which opens their
  browser (see `EXTERNAL_SEARCH_PRIVACY.md`).

### The optional update phase (later)

Signed packs can be published next to the app downloads, and installed from a file. If automatic updates are
added later they must keep this shape: signed packs only, verification before installation, the previous pack
kept on failure, the feature optional and visible, no scraping, and no use of community content as training data.

## Interface

The inspector section **“Why does OriginLens think this?”** shows, in order: what OriginLens saw on this Mac,
which app owns the item, the matching knowledge entry (with its content kind, conditions and contraindications),
any disagreement, the sources with their publishers and licences, and a plain-language paragraph about what is
still uncertain. Evidence quality is a badge with a symbol and words, never colour alone; community-informed
results additionally carry a "Community-informed" badge and, when nothing but community reports back them:

> This conclusion is based mainly on community reports and has not been confirmed by official documentation.
> Review before removing.

Settings › Knowledge shows the active pack, the attribution registry, the import and revert actions, and the
feedback controls. Diagnostics reports load failures and validation warnings.

## Tests

- `OriginLensKnowledgeTests/KnowledgeProviderTests` — tiers, single and multiple community sources, conflicts,
  staleness, unsupported versions, local contradictions, scope, protected paths, feedback.
- `OriginLensKnowledgeTests/KnowledgePackTests` — validation, licences, Reddit link-only, signing, tampering,
  untrusted keys, failed installs, version changes.
- `OriginLensKnowledgeTests/PrivacyAndFeedbackTests` — query generation, redaction, feedback staying local.
- `OriginLensKnowledgeTests/CommunityKnowledgeAcceptanceTests` — the acceptance properties: community evidence
  improves explanations, never overrides protections, never approves deletion; everything works offline; no
  networking code exists; the app has no network entitlement.
- `OriginLensKnowledgeTests/BundledKnowledgePackTests` — the pack that actually ships.
- `knowledge-pipeline` tests — adapters, terms gate, review gate, conflicts, pack build, attribution, signing,
  and a regression run over the curated inputs in this repository.
