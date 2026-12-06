@testable import OriginLensCore
import XCTest

final class SafetyModelTests: XCTestCase {
    func testUnknownIsStricterThanReviewRequired() {
        XCTAssertGreaterThan(SafetyLevel.unknown, .reviewRequired)
        XCTAssertEqual(SafetyLevel.reviewRequired.stricter(.unknown), .unknown)
        XCTAssertEqual(SafetyLevel.protected.stricter(.safe), .protected)
        XCTAssertEqual(SafetyLevel.safe.stricter(.lowRisk), .lowRisk)
    }

    func testOnlyLowerLevelsAreSuggestedForCleanup() {
        XCTAssertTrue(SafetyLevel.safe.isSuggestedForCleanup)
        XCTAssertTrue(SafetyLevel.lowRisk.isSuggestedForCleanup)
        XCTAssertTrue(SafetyLevel.reviewRequired.isSuggestedForCleanup)
        XCTAssertFalse(SafetyLevel.unknown.isSuggestedForCleanup)
        XCTAssertFalse(SafetyLevel.highRisk.isSuggestedForCleanup)
        XCTAssertFalse(SafetyLevel.protected.isSuggestedForCleanup)
        XCTAssertFalse(SafetyLevel.protected.canBeReviewedForCleanup)
    }

    func testActionsAreClampedToSafetyLevel() {
        XCTAssertEqual(RecommendedAction.moveToTrash.clamped(to: .protected), .protected)
        XCTAssertEqual(RecommendedAction.moveToTrash.clamped(to: .highRisk), .archive)
        XCTAssertEqual(RecommendedAction.moveToTrash.clamped(to: .unknown), .review)
        XCTAssertEqual(RecommendedAction.moveToTrash.clamped(to: .reviewRequired), .review)
        XCTAssertEqual(RecommendedAction.moveToTrash.clamped(to: .lowRisk), .moveToTrash)
        XCTAssertEqual(RecommendedAction.keep.clamped(to: .safe), .keep)
    }

    func testClassificationResultNeverCarriesAMorePermissiveAction() {
        let result = ClassificationResult(
            category: .caches, safetyLevel: .protected, confidence: 1.4, riskScore: -2, explanation: "x",
            evidence: [], recommendedAction: .moveToTrash, ruleIdentifier: "test"
        )
        XCTAssertEqual(result.recommendedAction, .protected)
        XCTAssertEqual(result.confidence, 1)
        XCTAssertEqual(result.riskScore, 0)
    }

    func testAddingEvidenceCanOnlyMakeSafetyStricter() {
        let base = ClassificationResult(
            category: .caches, safetyLevel: .reviewRequired, confidence: 0.8, riskScore: 0.4, explanation: "Base.",
            evidence: [], recommendedAction: .review, ruleIdentifier: "test"
        )
        let relaxed = base.adding(evidence: [Evidence(kind: .heuristic, summary: "x", riskImpact: -0.5)], stricterSafety: .safe)
        XCTAssertEqual(relaxed.safetyLevel, .reviewRequired)
        let stricter = base.adding(evidence: [], stricterSafety: .highRisk, note: "Careful.")
        XCTAssertEqual(stricter.safetyLevel, .highRisk)
        XCTAssertEqual(stricter.explanation, "Base. Careful.")
        XCTAssertGreaterThanOrEqual(stricter.riskScore, SafetyLevel.highRisk.baseRisk * 0.9)
    }

    func testConfidenceAndRiskDescriptionsExplainTheNumbers() {
        let result = ClassificationResult(
            category: .caches, safetyLevel: .lowRisk, confidence: 0.92, riskScore: 0.18, explanation: "",
            evidence: [], recommendedAction: .moveToTrash, ruleIdentifier: "test"
        )
        XCTAssertEqual(result.confidenceBand, .high)
        XCTAssertEqual(result.riskBand, .minimal)
        XCTAssertTrue(result.confidenceDescription.contains("92%"))
        XCTAssertTrue(result.riskDescription.contains("18%"))
        XCTAssertEqual(ConfidenceBand(0.3), .low)
        XCTAssertEqual(ConfidenceBand(0.6), .moderate)
        XCTAssertEqual(RiskBand(0.6), .elevated)
        XCTAssertEqual(RiskBand(0.9), .severe)
    }

    func testEverySafetyLevelHasNonColorPresentation() {
        let symbols = Set(SafetyLevel.allCases.map(\.symbolName))
        XCTAssertEqual(symbols.count, SafetyLevel.allCases.count, "Each level needs a distinct symbol so color is never the only cue")
        for level in SafetyLevel.allCases {
            XCTAssertFalse(level.title.isEmpty)
            XCTAssertFalse(level.summary.isEmpty)
        }
    }

    func testCategoryCodesAreUniqueAndRoundTrip() {
        let codes = FileCategory.allCases.map(\.code)
        XCTAssertEqual(Set(codes).count, codes.count)
        for category in FileCategory.allCases {
            XCTAssertEqual(FileCategory(code: category.code), category)
        }
        XCTAssertEqual(FileCategory(code: 250), .unknown)
        XCTAssertEqual(FileCategory.buildOutputs.family, .developerArtifacts)
        XCTAssertEqual(FileCategory.crashReports.family, .logs)
    }

    func testUserSettingsDecodeToleratesMissingKeys() throws {
        let data = Data(#"{"hasCompletedOnboarding": true, "exclusions": ["/tmp/x"]}"#.utf8)
        let settings = try JSONDecoder().decode(UserSettings.self, from: data)
        XCTAssertTrue(settings.hasCompletedOnboarding)
        XCTAssertEqual(settings.exclusions, ["/tmp/x"])
        XCTAssertFalse(settings.intelligence.remoteProviderEnabled)
        XCTAssertFalse(settings.intelligence.remoteProcessingAllowed)
        XCTAssertEqual(settings.sizeMode, .allocated)
    }

    func testRemoteProcessingRequiresBothOptInAndConsent() {
        var intelligence = IntelligenceSettings()
        XCTAssertFalse(intelligence.remoteProcessingAllowed)
        intelligence.remoteProviderEnabled = true
        XCTAssertFalse(intelligence.remoteProcessingAllowed)
        intelligence.remoteConsentGrantedAt = Date()
        XCTAssertTrue(intelligence.remoteProcessingAllowed)
    }

    func testDuplicateGroupReclaimableIgnoresSharedStorage() {
        func copy(_ path: String, inode: UInt64, content: UInt64? = nil, days: Double) -> DuplicateCopy {
            DuplicateCopy(
                url: URL(fileURLWithPath: path), nodeID: nil, logicalBytes: 100, allocatedBytes: 100,
                modifiedAt: Date(timeIntervalSinceReferenceDate: days * 86_400), createdAt: nil, fileIdentifier: inode,
                contentIdentifier: content, isInSensitiveLocation: false
            )
        }
        let group = DuplicateGroup(contentHash: "abc", fileSize: 100, copies: [
            copy("/a", inode: 1, days: 1), copy("/b", inode: 1, days: 2), copy("/c", inode: 3, days: 3),
        ])
        XCTAssertEqual(group.copyCount, 3)
        XCTAssertEqual(group.physicalCopyCount, 2)
        XCTAssertEqual(group.reclaimableBytes, 100)
        XCTAssertTrue(group.containsHardLinks)
        XCTAssertEqual(group.oldestCopy?.url.path, "/a")
        XCTAssertEqual(group.newestCopy?.url.path, "/c")

        let clones = DuplicateGroup(contentHash: "def", fileSize: 100, copies: [
            copy("/x", inode: 7, content: 42, days: 1), copy("/y", inode: 8, content: 42, days: 1),
        ])
        XCTAssertEqual(clones.reclaimableBytes, 0)
        XCTAssertTrue(clones.recommendation.contains("share the same storage"))
    }
}

final class LocalizationResourceTests: XCTestCase {
    func testEnglishStringsFileIsCompleteAndMatchesDefaults() throws {
        let path = try XCTUnwrap(Bundle.module.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en"))
        let strings = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
        XCTAssertGreaterThan(strings.count, 400, "Regenerate with scripts/generate_package_strings.py")
        for level in SafetyLevel.allCases {
            XCTAssertTrue(strings.values.contains(level.title), level.title)
        }
        XCTAssertEqual(strings["category.caches"], FileCategory.caches.title)
        XCTAssertEqual(strings["action.trash"], RecommendedAction.moveToTrash.title)
    }
}
