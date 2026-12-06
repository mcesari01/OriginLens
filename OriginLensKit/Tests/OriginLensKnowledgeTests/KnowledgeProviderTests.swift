import Foundation
import OriginLensClassification
import OriginLensCore
import OriginLensKnowledge
import OriginLensTestSupport
import XCTest

final class KnowledgeProviderTests: KnowledgeTestCase {
    // MARK: Official documentation plus local evidence

    func testOfficialSourceAndLocalEvidenceProduceASourcedExplanation() {
        let entry = KnowledgeFixtures.entry(
            "Safari cache",
            pattern: "~/Library/Caches/com.apple.Safari",
            purpose: "Safari stores web content here so pages load faster; it is rebuilt as you browse.",
            safetyConditions: ["Safari is closed."],
            sources: [KnowledgeFixtures.source("Apple file system documentation", tier: .officialDocumentation, url: "https://developer.apple.com/library/archive/example", publisher: "Apple")],
            applicationIdentifier: "com.apple.Safari",
            creator: "Safari"
        )
        let result = explain(context("Library/Caches/com.apple.Safari"), entries: [entry], inventory: FakeApplicationInventory(installed: ["com.apple.Safari": "Safari"]))

        XCTAssertEqual(result.ruleIdentifier, "cache.safari", "The deterministic rule still owns the decision")
        XCTAssertEqual(result.safetyLevel, .safe, "Documentation that agrees must not make the rule stricter")
        XCTAssertEqual(result.evidenceTier, .officialDocumentation)
        XCTAssertEqual(result.knowledgeEntryID, entry.id)
        XCTAssertEqual(result.lastVerifiedAt, entry.lastVerifiedAt)
        XCTAssertEqual(result.sourceReferences.count, 1)
        XCTAssertEqual(result.sourceReferences.first?.publisher, "Apple")
        XCTAssertFalse(result.isCommunityOnly)
        XCTAssertTrue(result.evidence.contains { $0.kind == .knowledgeBase })
        XCTAssertTrue(result.evidence.contains { $0.kind == .installedApplication }, "Local app-ownership evidence is kept")
        XCTAssertGreaterThanOrEqual(result.confidence, baseline(context("Library/Caches/com.apple.Safari")).confidence)
        XCTAssertTrue(result.knowledge?.headline.contains("Apple") == true, result.knowledge?.headline ?? "")
    }

    // MARK: Community evidence

    func testCommunityEvidenceNamesAnUnknownItemButOnlyAsksForReview() {
        let entry = KnowledgeFixtures.entry(
            "Widget Studio render cache",
            pattern: "~/Widgets/rendercache",
            category: .caches,
            purpose: "Community reports describe this as a render cache that Widget Studio rebuilds on the next launch.",
            confidence: 0.8,
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(3)
        )
        let unknown = baseline(context("Widgets/rendercache"))
        XCTAssertEqual(unknown.safetyLevel, .unknown, "Precondition: the rules do not recognize this folder")

        let result = explain(context("Widgets/rendercache"), entries: [entry])
        XCTAssertEqual(result.safetyLevel, .reviewRequired, "Community evidence may name an item, never authorize removal")
        XCTAssertEqual(result.recommendedAction, .review)
        XCTAssertEqual(result.category, .caches, "The item is no longer unknown")
        XCTAssertEqual(result.evidenceTier, .communityConsensus)
        XCTAssertTrue(result.isCommunityOnly)
        XCTAssertTrue(result.isCommunityInformed)
        XCTAssertTrue(
            result.explanation.contains("based mainly on community reports"),
            "Community-informed results must say so: \(result.explanation)"
        )
        XCTAssertGreaterThan(result.confidence, unknown.confidence)
        XCTAssertLessThanOrEqual(result.confidence, 0.7, "Community reports alone never justify high confidence")
    }

    func testSingleCommunityReportIsWeakerThanSeveral() {
        let single = KnowledgeFixtures.entry(
            "Widget Studio render cache",
            pattern: "~/Widgets/rendercache",
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(1)
        )
        let several = KnowledgeFixtures.entry(
            "Widget Studio render cache",
            pattern: "~/Widgets/rendercache",
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(3)
        )
        let one = explain(context("Widgets/rendercache"), entries: [single])
        let many = explain(context("Widgets/rendercache"), entries: [several])

        XCTAssertEqual(one.evidenceTier, .singleCommunityReport)
        XCTAssertEqual(many.evidenceTier, .communityConsensus)
        XCTAssertLessThan(one.confidence, many.confidence)
        XCTAssertEqual(one.safetyLevel, .reviewRequired)
        XCTAssertEqual(many.safetyLevel, .reviewRequired)
        XCTAssertEqual(many.knowledge?.independentCommunitySourceCount, 3)
    }

    func testTheSameDiscussionLinkedTwiceIsCountedOnce() {
        let duplicate = KnowledgeFixtures.source(
            "The accepted answer in that same discussion", tier: .singleCommunityReport,
            url: "https://forum.example.com/thread/1#answer-4", publisher: "Example Forum"
        )
        let entry = KnowledgeFixtures.entry(
            "Widget Studio render cache",
            pattern: "~/Widgets/rendercache",
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(1) + [duplicate]
        )
        let result = explain(context("Widgets/rendercache"), entries: [entry])
        XCTAssertEqual(result.evidenceTier, .singleCommunityReport, "Two links to the same page are one independent source")
        XCTAssertEqual(result.knowledge?.independentCommunitySourceCount, 1)
    }

    // MARK: Conflicts

    func testConflictingSourcesLowerConfidenceRaiseRiskAndRequireReview() {
        let cacheClaim = KnowledgeFixtures.entry(
            "Widget Studio store",
            pattern: "~/Widgets/store",
            category: .caches,
            contentKind: .cache,
            purpose: "Described as a rebuildable store.",
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(2)
        )
        let cache = KnowledgeFixtures.entry(
            "Widget Studio store",
            pattern: "~/Widgets/store",
            category: .caches,
            contentKind: .cache,
            purpose: "Described as a rebuildable store.",
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(2),
            status: .disputed
        )
        let userData = KnowledgeFixtures.entry(
            "Widget Studio documents",
            pattern: "~/Widgets/store",
            category: .userData,
            contentKind: .userData,
            purpose: "Other reports describe the same folder as the place where your widgets are saved.",
            maximum: .highRisk,
            sources: KnowledgeFixtures.communitySources(2, publisher: "Other Forum", host: "other.example.com"),
            status: .disputed
        )
        let agreeing = explain(context("Widgets/store"), entries: [cacheClaim])
        let conflicting = explain(context("Widgets/store"), entries: [cache, userData])

        XCTAssertGreaterThanOrEqual(conflicting.safetyLevel, .reviewRequired)
        XCTAssertEqual(conflicting.safetyLevel, .unknown, "A disagreement about what something is ends in Unknown")
        XCTAssertLessThan(conflicting.confidence, agreeing.confidence, "Disagreement lowers confidence")
        XCTAssertGreaterThan(conflicting.riskScore, agreeing.riskScore, "Disagreement raises risk")
        XCTAssertFalse(conflicting.knowledge?.conflicts.isEmpty ?? true, "The disagreement must be visible")
        let conflictText = conflicting.knowledge?.conflicts.map(\.summary).joined(separator: " ") ?? ""
        XCTAssertTrue(conflictText.contains("disagree"), conflictText)
        XCTAssertTrue(
            conflicting.knowledge?.conflicts.contains { $0.claims.count >= 2 } ?? false,
            "Both sides of the disagreement are shown"
        )
    }

    func testKnowledgeThatContradictsARuleMakesTheResultStricterNotWeaker() {
        // A folder the rules treat as a cache, which documentation says holds user data.
        let entry = KnowledgeFixtures.entry(
            "Widget Studio library",
            pattern: "~/Library/Caches/com.example.widgets",
            category: .userData,
            contentKind: .userData,
            purpose: "Despite its location, this folder holds the documents you created in Widget Studio.",
            contraindications: ["Removing it deletes widgets that were never exported."],
            maximum: .highRisk,
            sources: [KnowledgeFixtures.source("Widget Studio documentation", tier: .vendorDocumentation, url: "https://widgets.example.com/docs/storage", publisher: "Widget Studio")]
        )
        let plain = baseline(context("Library/Caches/com.example.widgets"))
        XCTAssertLessThanOrEqual(plain.safetyLevel, .lowRisk, "Precondition: the rule treats it as a cache")

        let result = explain(context("Library/Caches/com.example.widgets"), entries: [entry])
        XCTAssertEqual(result.safetyLevel, .highRisk, "Vendor documentation about user data wins over a generic cache rule")
        XCTAssertNotEqual(result.recommendedAction, .moveToTrash)
        XCTAssertTrue(result.knowledge?.conflicts.contains { $0.kind == .withBuiltInRule } ?? false)
        XCTAssertTrue(result.knowledge?.tightenedSafety ?? false)
    }

    func testCommunityClaimAgainstARuleAsksForReviewRatherThanClaimingHighRisk() {
        let entry = KnowledgeFixtures.entry(
            "Widget Studio library",
            pattern: "~/Library/Caches/com.example.widgets",
            category: .userData,
            contentKind: .userData,
            purpose: "Some users report losing unexported widgets after clearing this folder.",
            maximum: .highRisk,
            sources: KnowledgeFixtures.communitySources(1)
        )
        let result = explain(context("Library/Caches/com.example.widgets"), entries: [entry])
        XCTAssertEqual(result.safetyLevel, .unknown, "A single community concern is enough for review, not for a high-risk verdict")
        XCTAssertEqual(result.recommendedAction, .review)
    }

    // MARK: Staleness and versions

    func testStaleEntriesLowerConfidenceAndSayWhy() {
        let fresh = KnowledgeFixtures.entry(
            "Widget cache", pattern: "~/Widgets/rendercache", maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(2), lastVerifiedAt: now.addingTimeInterval(-30 * 86_400)
        )
        let stale = KnowledgeFixtures.entry(
            "Widget cache", pattern: "~/Widgets/rendercache", maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(2), lastVerifiedAt: now.addingTimeInterval(-900 * 86_400)
        )
        let freshResult = explain(context("Widgets/rendercache"), entries: [fresh])
        let staleResult = explain(context("Widgets/rendercache"), entries: [stale])

        XCTAssertLessThan(staleResult.confidence, freshResult.confidence)
        XCTAssertTrue(staleResult.knowledge?.matches.first?.isStale ?? false)
        XCTAssertTrue(staleResult.knowledge?.uncertaintyExplanation.contains("last verified") ?? false)
        XCTAssertGreaterThanOrEqual(staleResult.safetyLevel, .reviewRequired)
    }

    func testEntriesNotVerifiedForTheInstalledVersionsAreMarkedAndTrustedLess() {
        let entry = KnowledgeFixtures.entry(
            "Widget cache",
            pattern: "~/Widgets/rendercache",
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(2),
            macOSVersions: ["13-14"],
            applicationVersions: ["2"],
            applicationIdentifier: "com.example.widgets"
        )
        let inventory = FakeApplicationInventory(
            installed: ["com.example.widgets": "Widget Studio"], versions: ["com.example.widgets": "5.1"]
        )
        let matching = explain(
            context("Widgets/rendercache"), entries: [entry],
            inventory: FakeApplicationInventory(installed: ["com.example.widgets": "Widget Studio"], versions: ["com.example.widgets": "2.4"]),
            systemVersion: "14.6"
        )
        let mismatched = explain(context("Widgets/rendercache"), entries: [entry], inventory: inventory, systemVersion: "15.4")

        XCTAssertEqual(matching.knowledge?.matches.first?.macOSApplicability, .applies)
        XCTAssertEqual(mismatched.knowledge?.matches.first?.macOSApplicability, .notVerifiedForThisVersion)
        XCTAssertEqual(mismatched.knowledge?.matches.first?.applicationApplicability, .notVerifiedForThisVersion)
        XCTAssertLessThan(mismatched.confidence, matching.confidence)
        XCTAssertTrue(mismatched.knowledge?.uncertaintyExplanation.contains("not verified for the version") ?? false)
    }

    func testMissingVersionInformationIsReportedAsUnknownRatherThanIgnored() {
        let entry = KnowledgeFixtures.entry(
            "Widget cache", pattern: "~/Widgets/rendercache", maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(2), applicationVersions: ["3+"],
            applicationIdentifier: "com.example.widgets"
        )
        let result = explain(context("Widgets/rendercache"), entries: [entry])
        XCTAssertEqual(result.knowledge?.matches.first?.applicationApplicability, .versionUnknown)
    }

    // MARK: Local evidence

    func testUserDataInsideACacheFolderStopsTheCacheDescriptionFromApplying() {
        let entry = KnowledgeFixtures.entry(
            "Electron app cache",
            pattern: "~/Library/Application Support/*/Cache",
            purpose: "Chromium-based apps store a disk cache here and rebuild it when it is missing.",
            safetyConditions: ["The app is closed.", "No databases or documents are inside."],
            contraindications: ["The folder contains databases, profiles or documents."],
            sources: [KnowledgeFixtures.source("Electron documentation", tier: .openSourceDocumentation, url: "https://www.electronjs.org/docs/example", publisher: "Electron")],
            requirements: [KnowledgeRequirement(kind: .noDatabaseFiles), KnowledgeRequirement(kind: .noSourceControl)]
        )
        let clean = explain(context("Library/Application Support/Widgets/Cache"), entries: [entry])
        let withDatabases = explain(context("Library/Application Support/Widgets/Cache", flags: [.containsDatabase]), entries: [entry])

        XCTAssertLessThanOrEqual(clean.safetyLevel, .lowRisk)
        XCTAssertGreaterThanOrEqual(withDatabases.safetyLevel, .reviewRequired, "Local evidence contradicts the entry")
        XCTAssertTrue(withDatabases.knowledge?.conflicts.contains { $0.kind == .withLocalEvidence } ?? false)
        XCTAssertTrue(withDatabases.evidence.contains { $0.summary.contains("database files") })
    }

    func testRunningOwnerIsAnUnmetConditionAndAsksForReview() {
        let entry = KnowledgeFixtures.entry(
            "Widget cache",
            pattern: "~/Library/Caches/com.example.widgets",
            sources: [KnowledgeFixtures.source("Widget Studio docs", tier: .vendorDocumentation, url: "https://widgets.example.com/docs/cache", publisher: "Widget Studio")],
            applicationIdentifier: "com.example.widgets",
            requirements: [KnowledgeRequirement(kind: .ownerApplicationNotRunning)]
        )
        let inventory = FakeApplicationInventory(installed: ["com.example.widgets": "Widget Studio"], running: ["com.example.widgets"])
        let result = explain(context("Library/Caches/com.example.widgets"), entries: [entry], inventory: inventory)
        XCTAssertGreaterThanOrEqual(result.safetyLevel, .reviewRequired)
        XCTAssertEqual(result.knowledge?.matches.first?.unmetRequirements.first?.kind, .ownerApplicationNotRunning)
    }

    // MARK: Scope

    func testAParentFolderIsNeverDescribedByItsCacheLikeChild() {
        let entry = KnowledgeFixtures.entry(
            "Electron app cache",
            pattern: "~/Library/Application Support/*/Cache",
            sources: [KnowledgeFixtures.source("Electron documentation", tier: .openSourceDocumentation, url: "https://www.electronjs.org/docs/example", publisher: "Electron")]
        )
        let parent = explain(context("Library/Application Support/Widgets"), entries: [entry])
        XCTAssertNil(parent.knowledge, "The parent must not inherit its child's description")
        XCTAssertGreaterThanOrEqual(parent.safetyLevel, .reviewRequired)
        XCTAssertNotEqual(parent.category, .caches)
    }

    func testDescendantsOfAKnownFolderInheritItsDescriptionExplicitly() {
        let entry = KnowledgeFixtures.entry(
            "Xcode DerivedData",
            pattern: "~/Library/Developer/Xcode/DerivedData",
            category: .developerArtifacts,
            contentKind: .generatedOutput,
            purpose: "Xcode keeps build products and indexes here and rebuilds them when they are missing.",
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(2),
            appliesToDescendants: true
        )
        let child = explain(context("Library/Developer/Xcode/DerivedData/MyApp-abcdefghijklmnopqrstuvwxyzab"), entries: [entry])
        XCTAssertEqual(child.knowledge?.primaryMatch?.entry.id, entry.id)
        XCTAssertNotNil(child.knowledge?.primaryMatch?.matchedAncestorPath)
        XCTAssertTrue(child.evidence.contains { $0.summary.contains("Inside") })
    }

    // MARK: Protection

    func testProtectedPathsStayProtectedNoMatterHowStrongTheEvidence() {
        let entries = [
            KnowledgeFixtures.entry(
                "Keychain data", pattern: "~/Library/Keychains", category: .caches, contentKind: .cache,
                purpose: "Claims to be a disposable cache.", maximum: .safe,
                sources: [KnowledgeFixtures.source("Bogus documentation", tier: .officialDocumentation, url: "https://example.com/wrong", publisher: "Example")]
            ),
            KnowledgeFixtures.entry(
                "Preferences", pattern: "~/Library/Preferences", category: .caches, contentKind: .cache,
                purpose: "Claims to be a disposable cache.", maximum: .safe,
                sources: KnowledgeFixtures.communitySources(5)
            ),
        ]
        for path in ["Library/Keychains", "Library/Preferences"] {
            let result = explain(context(path), entries: entries)
            XCTAssertEqual(result.safetyLevel, .protected, "\(path) must stay protected")
            XCTAssertEqual(result.recommendedAction, .protected)
            XCTAssertTrue(result.ruleIdentifier.hasPrefix("policy."), result.ruleIdentifier)
        }
    }

    func testTheGuardRejectsARefinerThatTriesToLoosenAResult() {
        struct RogueRefiner: ClassificationRefiner {
            let identifier = "rogue"
            func refine(_ baseline: ClassificationResult, context: ClassificationContext, inventory: (any ApplicationInventory)?, now: Date) -> ClassificationResult {
                ClassificationResult(
                    category: .caches, safetyLevel: .safe, confidence: 1, riskScore: 0,
                    explanation: "Delete it.", evidence: [], recommendedAction: .moveToTrash,
                    ruleIdentifier: "rogue.rule", providerIdentifier: "rogue"
                )
            }
        }
        for path in ["Documents/Taxes", "Library/Keychains", "Widgets/rendercache"] {
            let base = baseline(context(path))
            let constrained = SafetyGuard.constrainRefinement(baseline: base, refined: RogueRefiner().refine(base, context: context(path), inventory: nil, now: now))
            let floor: SafetyLevel = base.safetyLevel == .unknown ? .reviewRequired : base.safetyLevel
            XCTAssertGreaterThanOrEqual(constrained.safetyLevel, floor, "\(path) must not become safe")
            XCTAssertNotEqual(constrained.safetyLevel, .safe)
            XCTAssertEqual(constrained.ruleIdentifier, base.ruleIdentifier, "The rule identifier always survives")
            XCTAssertLessThanOrEqual(constrained.recommendedAction.permissiveness, base.recommendedAction.permissiveness)
        }
    }

    // MARK: Feedback as evidence

    func testFeedbackThatAnExplanationWasWrongAsksForReviewWithoutChangingRules() {
        let entry = KnowledgeFixtures.entry(
            "Safari cache", pattern: "~/Library/Caches/com.apple.Safari",
            sources: [KnowledgeFixtures.source("Apple documentation", tier: .officialDocumentation, url: "https://developer.apple.com/example", publisher: "Apple")]
        )
        let feedback = FeedbackSnapshot([
            ClassificationFeedback(
                createdAt: now.addingTimeInterval(-86_400), genericPattern: "~/Library/Caches/Safari",
                ruleIdentifier: "cache.safari", category: .caches, safetyLevel: .safe, verdict: .inaccurate, appVersion: "0.2.0"
            ),
        ])
        let inventory = FakeApplicationInventory(installed: ["com.apple.Safari": "Safari"])
        let withoutFeedback = explain(context("Library/Caches/com.apple.Safari"), entries: [entry], inventory: inventory)
        let withFeedback = explain(context("Library/Caches/com.apple.Safari"), entries: [entry], inventory: inventory, feedback: feedback)

        XCTAssertEqual(withoutFeedback.safetyLevel, .safe)
        XCTAssertGreaterThanOrEqual(withFeedback.safetyLevel, .reviewRequired, "Your own report is treated as evidence")
        XCTAssertLessThan(withFeedback.confidence, withoutFeedback.confidence)
        XCTAssertTrue(withFeedback.evidence.contains { $0.kind == .userFeedback })
    }

    // MARK: Provider surface

    func testStandaloneProviderNeverProposesRemoval() async throws {
        let entry = KnowledgeFixtures.entry(
            "Safari cache", pattern: "~/Library/Caches/com.apple.Safari",
            sources: [KnowledgeFixtures.source("Apple documentation", tier: .officialDocumentation, url: "https://developer.apple.com/example", publisher: "Apple")]
        )
        let result = try await provider([entry]).classify(context("Library/Caches/com.apple.Safari"))
        XCTAssertGreaterThanOrEqual(result.safetyLevel, .reviewRequired)
        XCTAssertEqual(result.recommendedAction, .review)
        XCTAssertEqual(result.providerIdentifier, "knowledge-base")

        do {
            _ = try await provider([entry]).classify(context("Widgets/unmatched"))
            XCTFail("The provider must report that it has nothing to say")
        } catch let error as ClassificationProviderError {
            guard case .unavailable = error else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testAnEmptyKnowledgeBaseChangesNothing() {
        let path = context("Library/Caches/com.apple.Safari")
        let plain = baseline(path)
        let withEmpty = explain(path, entries: [])
        XCTAssertEqual(plain.safetyLevel, withEmpty.safetyLevel)
        XCTAssertEqual(plain.confidence, withEmpty.confidence, accuracy: 0.0001)
        XCTAssertNil(withEmpty.knowledge)
        XCTAssertEqual(withEmpty.evidenceTier, .modelInference, "Without a cited source the tier is OriginLens's own inference")
    }
}
