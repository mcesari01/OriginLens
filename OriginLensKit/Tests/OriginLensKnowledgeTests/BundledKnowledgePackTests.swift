import Foundation
import OriginLensClassification
import OriginLensCore
import OriginLensKnowledge
import OriginLensScanner
import OriginLensTestSupport
import XCTest

/// Tests for the pack that actually ships inside the app.
final class BundledKnowledgePackTests: XCTestCase {
    static let home = "/Users/tester"
    let engine = ClassificationEngine(homeDirectory: URL(fileURLWithPath: BundledKnowledgePackTests.home))
    let now = Date()

    lazy var report = KnowledgeLoader.loadBundled(now: now)
    lazy var pack = report.base.pack

    func provider(feedback: FeedbackSnapshot = .empty) -> KnowledgeBaseClassificationProvider {
        KnowledgeBaseClassificationProvider(
            base: report.base, feedback: feedback, systemVersion: "15.4.0", homeDirectory: Self.home
        )
    }

    func explain(_ relativePath: String, flags extra: NodeFlags = [], inventory: (any ApplicationInventory)? = nil) -> ClassificationResult {
        var flags: NodeFlags = [.directory]
        flags.formUnion(extra)
        let context = ClassificationContext(
            location: engine.location(for: Self.home + "/" + relativePath),
            kind: .directory, flags: flags, logicalSize: 500 * 1_048_576, allocatedSize: 500 * 1_048_576,
            modified: now.addingTimeInterval(-120 * 86_400), newestModified: now.addingTimeInterval(-120 * 86_400)
        )
        let builder = NodeContextBuilder(classifier: engine, refiner: provider())
        return builder.explain(context, inventory: inventory, now: now)
    }

    func testTheBundledPackLoadsCleanly() {
        XCTAssertTrue(report.failures.isEmpty, report.failures.joined(separator: "; "))
        XCTAssertEqual(report.base.origin, .bundled)
        XCTAssertGreaterThanOrEqual(pack.entries.count, 15)
        XCTAssertEqual(pack.entries.count, report.base.usableEntryCount, "Every entry in the pack is usable")
        XCTAssertFalse(KnowledgePackValidator.validate(pack, now: now).hasErrors)
        XCTAssertGreaterThanOrEqual(pack.version, 1)
    }

    func testEverySourceIsAttributedAndSafeToOpen() {
        XCTAssertFalse(pack.sources.isEmpty)
        for source in pack.sources {
            XCTAssertTrue(source.isSafeToOpen, "\(source.url) must be an https link")
            XCTAssertFalse(source.publisher.isEmpty)
            XCTAssertFalse(source.title.isEmpty)
            let host = (source.url.host ?? "").lowercased()
            if host.contains("reddit.com") {
                XCTAssertEqual(source.usage, .linkOnly, "Reddit content is never reused")
                XCTAssertNotNil(source.attributionText)
            }
            if host.contains("stackoverflow.com") || host.contains("stackexchange.com") {
                XCTAssertTrue(source.licenseText?.contains("CC BY-SA") ?? false)
                XCTAssertNotNil(source.attributionText)
            }
            if source.tier.isCommunity {
                XCTAssertNotNil(source.attributionText, "Community sources must record attribution")
            }
        }
    }

    func testNoEntryContainsLongPassages() {
        for entry in pack.entries {
            XCTAssertLessThanOrEqual(entry.purposeSummary.count, KnowledgePackValidator.maximumSummaryLength, entry.title)
            for text in entry.safetyConditions + entry.contraindications {
                XCTAssertLessThanOrEqual(text.count, KnowledgePackValidator.maximumConditionLength, entry.title)
            }
            XCTAssertFalse(entry.purposeSummary.contains("\""), "Summaries are written, not quoted: \(entry.title)")
        }
    }

    func testCommunityOnlyEntriesNeverAllowRemovalOnTheirOwn() {
        for entry in pack.entries where entry.isCommunityOnly {
            XCTAssertGreaterThanOrEqual(entry.maximumRecommendedSafetyLevel, .reviewRequired, entry.title)
            XCTAssertGreaterThanOrEqual(entry.supportedSafetyCeiling, .reviewRequired, entry.title)
        }
    }

    func testDocumentedCachesKeepTheirRuleAndGainSources() {
        let result = explain("Library/Caches/com.apple.Safari", inventory: FakeApplicationInventory(installed: ["com.apple.Safari": "Safari"]))
        XCTAssertEqual(result.ruleIdentifier, "cache.safari")
        XCTAssertEqual(result.safetyLevel, .safe)
        XCTAssertEqual(result.evidenceTier, .officialDocumentation)
        XCTAssertTrue(result.sourceReferences.contains { $0.publisher == "Apple" })
        XCTAssertFalse(result.isCommunityOnly)
    }

    func testDerivedDataIsExplainedByCommunityEvidenceAndSaysSo() {
        let result = explain("Library/Developer/Xcode/DerivedData")
        XCTAssertEqual(result.knowledge?.primaryMatch?.entry.title, "Xcode DerivedData")
        XCTAssertEqual(result.evidenceTier, .communityConsensus)
        XCTAssertTrue(result.isCommunityOnly)
        XCTAssertTrue(result.explanation.contains("community reports"), result.explanation)
        XCTAssertEqual(result.knowledge?.independentCommunitySourceCount, 2)
        XCTAssertTrue(result.knowledge?.headline.contains("community discussion") ?? false, result.knowledge?.headline ?? "")
    }

    func testDerivedDataAsksForReviewWhileXcodeIsRunning() {
        let running = FakeApplicationInventory(installed: ["com.apple.dt.Xcode": "Xcode"], running: ["com.apple.dt.Xcode"])
        let result = explain("Library/Developer/Xcode/DerivedData", inventory: running)
        XCTAssertGreaterThanOrEqual(result.safetyLevel, .reviewRequired)
        XCTAssertEqual(result.knowledge?.matches.first?.unmetRequirements.first?.kind, .ownerApplicationNotRunning)
    }

    func testBrowserProfilesAndBackupsAreProtectedFromCleanup() {
        for path in [
            "Library/Application Support/Google/Chrome",
            "Library/Application Support/MobileSync/Backup",
            "Library/Containers/com.docker.docker/Data/vms",
        ] {
            let result = explain(path)
            XCTAssertGreaterThanOrEqual(result.safetyLevel, .highRisk, path)
            XCTAssertNotEqual(result.recommendedAction, .moveToTrash, path)
            XCTAssertFalse(result.sourceReferences.isEmpty, "\(path) should explain itself with sources")
        }
    }

    func testThumbnailsInsideAPhotosLibraryAreNotTreatedAsACache() {
        let result = explain("Pictures/Photos Library.photoslibrary/resources/derivatives")
        XCTAssertGreaterThanOrEqual(result.safetyLevel, .highRisk)
        XCTAssertEqual(result.knowledge?.primaryMatch?.entry.contentKind, .userData)
        XCTAssertNotNil(result.knowledge?.primaryMatch?.matchedAncestorPath)
    }

    func testAnApplicationSupportFolderIsNotDisposableBecauseItContainsACache() {
        let parent = explain("Library/Application Support/Slack")
        let child = explain("Library/Application Support/Slack/Cache")
        XCTAssertGreaterThanOrEqual(parent.safetyLevel, .reviewRequired)
        XCTAssertNotEqual(parent.recommendedAction, .moveToTrash)
        XCTAssertEqual(parent.knowledge?.primaryMatch?.entry.contentKind, .applicationSupport)
        XCTAssertEqual(child.knowledge?.primaryMatch?.entry.contentKind, .cache)
        XCTAssertLessThanOrEqual(child.safetyLevel, parent.safetyLevel)
    }

    func testACacheFolderFullOfDatabasesAsksForReview() {
        let clean = explain("Library/Application Support/Slack/Cache")
        let suspicious = explain("Library/Application Support/Slack/Cache", flags: [.containsDatabase])
        XCTAssertLessThanOrEqual(clean.safetyLevel, .lowRisk)
        XCTAssertGreaterThanOrEqual(suspicious.safetyLevel, .reviewRequired)
        XCTAssertTrue(suspicious.knowledge?.conflicts.contains { $0.kind == .withLocalEvidence } ?? false)
    }

    func testSettingsFoldersAreNeverSuggestedForCleanup() {
        for path in ["Library/Application Support/JetBrains/IntelliJIdea2026.2", "Library/Application Support/Code/User"] {
            let result = explain(path)
            XCTAssertGreaterThanOrEqual(result.safetyLevel, .highRisk, path)
            XCTAssertEqual(result.knowledge?.primaryMatch?.entry.contentKind, .settings, path)
        }
    }

    func testAMixedFolderIsAlwaysReviewed() {
        let result = explain("Library/Application Support/Code")
        XCTAssertEqual(result.knowledge?.primaryMatch?.entry.contentKind, .mixed)
        XCTAssertGreaterThanOrEqual(result.safetyLevel, .reviewRequired)
    }

    func testTheInspectorAlwaysHasSomethingToShowForAMatchedItem() {
        let result = explain("Library/Caches/Homebrew")
        let knowledge = try? XCTUnwrap(result.knowledge)
        XCTAssertNotNil(knowledge)
        XCTAssertFalse(knowledge?.headline.isEmpty ?? true)
        XCTAssertFalse(knowledge?.uncertaintyExplanation.isEmpty ?? true)
        XCTAssertFalse(knowledge?.sources.isEmpty ?? true)
        XCTAssertNotNil(knowledge?.primaryMatch?.verificationText)
    }
}
