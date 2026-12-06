import CryptoKit
import Foundation
@testable import KnowledgePipelineKit
import OriginLensCore
import OriginLensKnowledge
import XCTest

final class PipelineTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_789_000_000) // 2026-09-16

    func terms(
        platform: String,
        decision: PlatformTermsRecord.Decision = .summariesAllowed,
        reviewedAt: String = "2026-09-01",
        licenseRequirement: String? = nil,
        enabled: Bool = true
    ) -> PlatformTermsRecord {
        PlatformTermsRecord(
            platform: platform, hosts: [], termsURLs: [URL(string: "https://example.com/terms")!],
            reviewedBy: "curator", reviewedAt: reviewedAt, decision: decision, enabled: enabled,
            licenseRequirement: licenseRequirement, attributionRequirement: nil, notes: nil
        )
    }

    func inputs(
        sources: [SourceRecord] = [],
        claims: [ClaimRecord] = [],
        entries: [EntryRecord] = [],
        reviews: [ReviewRecord] = [],
        platformTerms: [PlatformTermsRecord]? = nil
    ) -> PipelineInputs {
        PipelineInputs(
            root: URL(fileURLWithPath: "/tmp"), sources: sources, claims: claims, entries: entries,
            reviews: reviews,
            platformTerms: platformTerms ?? SourceAdapterKind.allCases.map { terms(platform: $0.platform) },
            regressionCases: []
        )
    }

    func source(
        _ key: String,
        url: String,
        adapter: SourceAdapterKind,
        tier: EvidenceTier? = nil,
        usage: SourceReference.Usage? = nil,
        attribution: String? = "Attribution",
        license: String? = nil
    ) -> SourceRecord {
        SourceRecord(
            key: key, title: "A page about caches", url: URL(string: url)!, publisher: "Publisher",
            adapter: adapter, tier: tier, publishedAt: nil, retrievedAt: "2026-09-10",
            attributionText: attribution, licenseText: license, usage: usage, notes: nil
        )
    }

    func claim(_ key: String, statement: String = "The tool rebuilds this folder when it is missing.", sources: [String], stance: ClaimRecord.Stance = .supports) -> ClaimRecord {
        ClaimRecord(key: key, statement: statement, stance: stance, sourceKeys: sources, reviewedBy: "curator", reviewedAt: "2026-09-10", notes: nil)
    }

    func entry(
        _ key: String,
        pattern: String = "~/Library/Caches/example",
        kind: KnowledgeContentKind = .cache,
        maximum: SafetyLevel = .safe,
        purposeClaim: String,
        supporting: [String] = [],
        status: KnowledgeStatus? = nil
    ) -> EntryRecord {
        EntryRecord(
            key: key, title: "Example cache", pattern: pattern, category: .caches, contentKind: kind,
            creator: "Example", applicationIdentifier: nil, regenerability: .automatic, appliesToDescendants: false,
            purposeClaim: purposeClaim, supportingClaims: supporting, safetyConditions: ["The app is closed."],
            contraindications: [], confidence: 0.9, maximumRecommendedSafetyLevel: NamedSafetyLevel(maximum),
            macOSVersions: nil, applicationVersions: nil, requirements: nil, status: status, lastVerifiedAt: "2026-09-10"
        )
    }

    func approved(_ input: PipelineInputs) -> PipelineInputs {
        let ledger = ReviewLedger(inputs: input)
        let reviews = input.entries.map { record in
            ReviewRecord(
                entryKey: record.key,
                contentHash: EntryGenerator.contentHash(of: record, claims: ledger.claims(for: record)),
                reviewer: "curator", reviewedAt: "2026-09-12", decision: "approved",
                checklist: ReviewRecord.Checklist(
                    platformTermsChecked: true, summariesAreOriginal: true, noLongExcerpts: true,
                    sourcesOpenedAndRead: true, safetyLevelJustified: true
                ),
                notes: nil
            )
        }
        return PipelineInputs(
            root: input.root, sources: input.sources, claims: input.claims, entries: input.entries,
            reviews: reviews, platformTerms: input.platformTerms, regressionCases: input.regressionCases
        )
    }

    // MARK: Source adapters

    func testSourcesMustMatchTheirAdapterAndTier() {
        let wrongHost = source("x", url: "https://example.com/page", adapter: .appleDocumentation)
        let wrongTier = source("y", url: "https://developer.apple.com/forums/thread/1", adapter: .appleDeveloperForums, tier: .officialDocumentation)
        let computedTier = source("z", url: "https://docs.example.com/page", adapter: .openSourceDocumentation, tier: .communityConsensus)
        let adapter = SourceAdapter(inputs: inputs(sources: [wrongHost, wrongTier, computedTier]), now: now)

        XCTAssertTrue(adapter.makeReference(from: wrongHost).issues.contains { $0.message.contains("does not belong to adapter") })
        XCTAssertTrue(adapter.makeReference(from: wrongTier).issues.contains { $0.message.contains("not allowed") })
        XCTAssertTrue(adapter.makeReference(from: computedTier).issues.contains { $0.message.contains("computed from several sources") })
    }

    func testRedditSourcesAreForcedToLinkOnlyAndStackExchangeNeedsItsLicence() {
        let reddit = source("r", url: "https://www.reddit.com/r/MacOS/comments/abc/def/", adapter: .reddit, usage: .summarized)
        let stack = source("s", url: "https://stackoverflow.com/questions/1/x", adapter: .stackExchange)
        let stackLicensed = source("s2", url: "https://stackoverflow.com/questions/2/x", adapter: .stackExchange, license: "CC BY-SA 4.0")
        let terms = SourceAdapterKind.allCases.map { kind in
            self.terms(
                platform: kind.platform,
                decision: kind == .reddit ? .linkOnly : .summariesAllowed,
                licenseRequirement: kind == .stackExchange ? "CC BY-SA" : nil
            )
        }
        let adapter = SourceAdapter(inputs: inputs(sources: [reddit, stack, stackLicensed], platformTerms: terms), now: now)

        let redditResult = adapter.makeReference(from: reddit)
        XCTAssertEqual(redditResult.reference?.usage, .linkOnly, "Reddit content is never reused")
        XCTAssertTrue(redditResult.issues.contains { $0.message.contains("links only") })
        XCTAssertTrue(adapter.makeReference(from: stack).issues.contains { $0.message.contains("licence") })
        XCTAssertFalse(adapter.makeReference(from: stackLicensed).issues.hasErrors)
    }

    func testAPlatformWithoutARecentTermsReviewIsRefused() {
        let record = source("x", url: "https://docs.example.com/page", adapter: .openSourceDocumentation)
        let missing = SourceAdapter(inputs: inputs(sources: [record], platformTerms: []), now: now)
        XCTAssertTrue(missing.makeReference(from: record).issues.contains { $0.message.contains("no platform-terms review") })

        let stale = SourceAdapter(
            inputs: inputs(sources: [record], platformTerms: [terms(platform: "opensource", reviewedAt: "2023-01-01")]), now: now
        )
        XCTAssertTrue(stale.makeReference(from: record).issues.contains { $0.message.contains("review them again") })

        let forbidden = SourceAdapter(
            inputs: inputs(sources: [record], platformTerms: [terms(platform: "opensource", decision: .doNotUse)]), now: now
        )
        XCTAssertNil(forbidden.makeReference(from: record).reference)
    }

    func testADisabledAdapterRefusesEverySourceFromThatPlatform() {
        let record = source("q", url: "https://stackoverflow.com/questions/1/x", adapter: .stackExchange, license: "CC BY-SA 4.0")
        let disabled = SourceAdapter(
            inputs: inputs(sources: [record], platformTerms: [terms(platform: "stackexchange", licenseRequirement: "CC BY-SA", enabled: false)]),
            now: now
        )
        let result = disabled.makeReference(from: record)
        XCTAssertNil(result.reference)
        XCTAssertTrue(result.issues.contains { $0.message.contains("adapter is disabled") }, "\(result.issues)")
    }

    func testTheShippedPolicyKeepsRedditAndStackExchangeDisabled() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let curated = try PipelineInputs.load(from: root)
        for platform in ["reddit", "stackexchange"] {
            let record = try XCTUnwrap(curated.platformTerms.first { $0.platform == platform })
            XCTAssertEqual(record.enabled, false, "\(platform) must stay disabled until a maintainer confirms its terms")
            XCTAssertTrue(record.reviewedBy.contains("Not verified"), "\(platform) review must say it is unconfirmed")
        }
        XCTAssertEqual(curated.platformTerms.first { $0.platform == "reddit" }?.decision, .linkOnly)

        // And nothing in the curated inputs cites them.
        for source in curated.sources {
            let host = URLNormalizer.host(of: source.url)
            XCTAssertFalse(host.contains("reddit"), "\(source.key) cites Reddit")
            XCTAssertFalse(host.contains("stackoverflow") || host.contains("stackexchange"), "\(source.key) cites Stack Exchange")
        }
    }

    func testDuplicateLinksToOneDiscussionAreReported() {
        let question = source("q", url: "https://stackoverflow.com/questions/12345/how-to", adapter: .stackExchange, license: "CC BY-SA 4.0")
        let answer = source("a", url: "https://stackoverflow.com/a/12345/9876", adapter: .stackExchange, license: "CC BY-SA 4.0")
        let issues = SourceAdapter(inputs: inputs(sources: [question, answer]), now: now).duplicates()
        XCTAssertTrue(issues.contains { $0.message.contains("one independent source") })
        XCTAssertEqual(URLNormalizer.canonical(question.url), URLNormalizer.canonical(answer.url))
    }

    // MARK: Normalization and claims

    func testSummariesMustBeShortAndOriginal() {
        XCTAssertTrue(ContentNormalizer.check(statement: String(repeating: "word ", count: 200), subject: "c").contains { $0.message.contains("limited to") })
        let quoted = "The documentation says \"this directory contains files that the system may delete when it needs the space back and more\"."
        XCTAssertTrue(ContentNormalizer.check(statement: quoted, subject: "c").contains { $0.message.contains("own words") })
        XCTAssertFalse(ContentNormalizer.check(statement: "The tool rebuilds this folder when it is missing.", subject: "c").hasErrors)
        XCTAssertEqual(ContentNormalizer.normalize("  a\n b \t c  "), "a b c")
    }

    func testCandidateSentencesHelpWithoutStoringTheDocument() {
        let document = "<p>The cache directory holds files the app can rebuild.</p><p>Unrelated marketing sentence about our mission statement.</p>"
        let candidates = ContentNormalizer.candidateSentences(in: document)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertTrue(candidates[0].contains("cache directory"))
    }

    // MARK: Entries, reviews and conflicts

    func testAnEntryNeedsAReviewThatMatchesItsCurrentText() {
        let base = inputs(
            sources: [source("doc", url: "https://docs.example.com/page", adapter: .openSourceDocumentation)],
            claims: [claim("c", sources: ["doc"])],
            entries: [entry("e", purposeClaim: "c")]
        )
        XCTAssertTrue(EntryGenerator(inputs: base, now: now).generate().issues.contains { $0.message.contains("no human review") })

        let reviewed = approved(base)
        XCTAssertFalse(EntryGenerator(inputs: reviewed, now: now).generate().issues.hasErrors)

        // Change the entry after the review: the stale review must be refused.
        let edited = PipelineInputs(
            root: reviewed.root, sources: reviewed.sources, claims: reviewed.claims,
            entries: [entry("e", pattern: "~/Library/Caches/other", purposeClaim: "c")],
            reviews: reviewed.reviews, platformTerms: reviewed.platformTerms, regressionCases: []
        )
        XCTAssertTrue(EntryGenerator(inputs: edited, now: now).generate().issues.contains { $0.message.contains("changed after it was reviewed") })
    }

    func testEntriesCannotClaimMoreThanTheirEvidenceAllows() {
        let community = inputs(
            sources: [source("forum", url: "https://developer.apple.com/forums/thread/1", adapter: .appleDeveloperForums)],
            claims: [claim("c", sources: ["forum"])],
            entries: [entry("e", maximum: .safe, purposeClaim: "c")]
        )
        let generated = EntryGenerator(inputs: approved(community), now: now).generate()
        XCTAssertTrue(generated.issues.contains { $0.message.contains("community evidence can never go below review") })
        XCTAssertTrue(generated.entries.isEmpty)
    }

    func testContradictingClaimsForceADisputedEntry() {
        let base = inputs(
            sources: [
                source("doc", url: "https://docs.example.com/page", adapter: .openSourceDocumentation),
                source("forum", url: "https://developer.apple.com/forums/thread/2", adapter: .appleDeveloperForums),
            ],
            claims: [
                claim("supports", sources: ["doc"]),
                claim("against", statement: "Other people report losing documents that were only stored here.", sources: ["forum"], stance: .contradicts),
            ],
            entries: [entry("e", maximum: .reviewRequired, purposeClaim: "supports", supporting: ["against"])]
        )
        XCTAssertTrue(EntryGenerator(inputs: approved(base), now: now).generate().issues.contains { $0.message.contains("must have status “disputed”") })
    }

    func testTwoEntriesThatDisagreeAboutOnePatternMustBeDisputed() {
        let base = inputs(
            sources: [source("doc", url: "https://docs.example.com/page", adapter: .openSourceDocumentation)],
            claims: [claim("c", sources: ["doc"])],
            entries: [
                entry("cache", pattern: "~/Widgets/store", kind: .cache, maximum: .safe, purposeClaim: "c"),
                entry("data", pattern: "~/Widgets/store", kind: .userData, maximum: .highRisk, purposeClaim: "c"),
            ]
        )
        XCTAssertTrue(EntryGenerator(inputs: approved(base), now: now).generate().issues.contains { $0.message.contains("mark every side") })
    }

    // MARK: Building, signing and attribution

    func testBuildingProducesAValidatedVersionedPack() throws {
        let base = approved(inputs(
            sources: [source("doc", url: "https://docs.example.com/page", adapter: .openSourceDocumentation)],
            claims: [claim("c", sources: ["doc"])],
            entries: [entry("e", purposeClaim: "c")]
        ))
        let builder = PackBuilder(inputs: base, now: now)
        let first = try builder.build(previous: nil)
        XCTAssertEqual(first.pack.version, 1)
        XCTAssertEqual(first.pack.entries.count, 1)
        XCTAssertFalse(KnowledgePackValidator.validate(first.pack, now: now).hasErrors)

        let unchanged = try builder.build(previous: first.pack)
        XCTAssertEqual(unchanged.pack.version, 1, "An unchanged pack keeps its version")

        let extended = approved(inputs(
            sources: base.sources, claims: base.claims,
            entries: base.entries + [entry("e2", pattern: "~/Library/Caches/another", purposeClaim: "c")]
        ))
        let bumped = try PackBuilder(inputs: extended, now: now).build(previous: first.pack)
        XCTAssertEqual(bumped.pack.version, 2)
        XCTAssertTrue(bumped.changes.contains { $0.hasPrefix("added") })
    }

    func testSigningProducesAPackTheAppAccepts() throws {
        let base = approved(inputs(
            sources: [source("doc", url: "https://docs.example.com/page", adapter: .openSourceDocumentation)],
            claims: [claim("c", sources: ["doc"])],
            entries: [entry("e", purposeClaim: "c")]
        ))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

        let key = Curve25519.Signing.PrivateKey()
        let keyURL = directory.appendingPathComponent("key")
        try key.rawRepresentation.base64EncodedString().write(to: keyURL, atomically: true, encoding: .utf8)

        let builder = PackBuilder(inputs: base, now: now)
        let pack = try builder.build(previous: nil).pack
        let signed = directory.appendingPathComponent("pack.olknowledge")
        let checksum = try builder.sign(pack, privateKeyPath: keyURL, keyIdentifier: "test", to: signed)
        XCTAssertEqual(checksum.count, 64)

        let descriptor = KnowledgePackSignature.publicKeyDescriptor(for: key, keyIdentifier: "test")
        let loaded = try KnowledgeLoader.loadSignedPack(at: signed, trust: KnowledgeTrustPolicy(descriptorList: descriptor), now: now)
        XCTAssertEqual(loaded.entries.count, 1)
        XCTAssertThrowsError(try KnowledgeLoader.loadSignedPack(at: signed, trust: .none, now: now))
    }

    func testAttributionListsEverySourceWithLicenceAndUse() throws {
        let base = approved(inputs(
            sources: [
                source("doc", url: "https://docs.example.com/page", adapter: .openSourceDocumentation),
                source("forum", url: "https://developer.apple.com/forums/thread/9", adapter: .appleDeveloperForums),
            ],
            claims: [claim("c", sources: ["doc", "forum"])],
            entries: [entry("e", maximum: .reviewRequired, purposeClaim: "c")]
        ))
        let pack = try PackBuilder(inputs: base, now: now).build(previous: nil).pack
        let markdown = AttributionGenerator.markdown(for: pack, generatedAt: now)
        XCTAssertTrue(markdown.contains("https://docs.example.com/page"))
        XCTAssertTrue(markdown.contains("https://developer.apple.com/forums/thread/9"))
        XCTAssertTrue(markdown.contains("does not imply"))
        XCTAssertTrue(markdown.contains("Summarized in our own words"))
    }

    // MARK: The pack that actually ships

    func testTheCuratedInputsInThisRepositoryBuildAndPassTheirRegressionCases() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let curated = try PipelineInputs.load(from: root)
        let generated = EntryGenerator(inputs: curated, now: Date()).generate()
        XCTAssertFalse(
            generated.issues.hasErrors,
            "The curated inputs must always build: \(generated.issues.errors.map(\.description).joined(separator: "; "))"
        )
        XCTAssertGreaterThanOrEqual(generated.entries.count, 15)

        let pack = try PackBuilder(inputs: curated, now: Date()).build(previous: nil).pack
        let failures = RegressionRunner(pack: pack, entriesByKey: generated.byKey).run(curated.regressionCases)
        XCTAssertTrue(failures.isEmpty, failures.map(\.description).joined(separator: "; "))

        // Every Reddit or Stack Exchange source must carry the attribution its platform requires.
        for source in pack.sources {
            let host = URLNormalizer.host(of: source.url)
            if host.hasSuffix("reddit.com") {
                XCTAssertEqual(source.usage, .linkOnly)
                XCTAssertNotNil(source.attributionText)
            }
            if host.hasSuffix("stackoverflow.com") || host.hasSuffix("stackexchange.com") {
                XCTAssertNotNil(source.licenseText)
                XCTAssertNotNil(source.attributionText)
            }
            XCTAssertEqual(source.url.scheme, "https")
        }
    }
}
