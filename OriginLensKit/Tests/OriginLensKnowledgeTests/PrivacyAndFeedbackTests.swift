import Foundation
import OriginLensCore
import OriginLensKnowledge
import OriginLensTestSupport
import XCTest

final class PrivacyAndFeedbackTests: XCTestCase {
    let home = "/Users/username"
    lazy var redactor = PathRedactor(homeDirectory: home)
    lazy var builder = CommunitySearchQueryBuilder(redactor: redactor)

    // MARK: Privacy-preserving queries

    func testTheDocumentedExampleIsReproducedExactly() {
        let request = builder.request(for: "/Users/username/Library/Application Support/SomeApp/Cache")
        XCTAssertEqual(request.query, "macOS SomeApp Application Support Cache safe to delete")
        XCTAssertEqual(request.genericPattern, "~/Library/Application Support/SomeApp/Cache")
        XCTAssertFalse(request.query.contains("username"))
        XCTAssertFalse(request.query.contains("/Users"))
    }

    func testProjectNamesFileNamesAndIdentifiersAreRemoved() {
        let project = builder.request(for: "/Users/username/Developer/AcmeBankingApp/node_modules")
        XCTAssertFalse(project.query.contains("AcmeBankingApp"))
        XCTAssertEqual(project.genericPattern, "~/Developer/<name>/node_modules")
        XCTAssertTrue(project.redactions.contains { $0.kind == .projectOrFolderName })
        XCTAssertTrue(project.redactions.contains { $0.kind == .userName })

        let file = builder.request(for: "/Users/username/Downloads/Contract-Jane-Doe-signed.pdf")
        XCTAssertFalse(file.query.lowercased().contains("jane"))
        XCTAssertFalse(file.query.lowercased().contains("contract"))
        XCTAssertTrue(file.query.contains("pdf file"))
        XCTAssertEqual(file.genericPattern, "~/Downloads/<file>.pdf")

        let identifier = builder.request(for: "/Users/username/Library/Containers/com.example.widgets/Data/Library/Caches/3F2504E0-4F89-11D3-9A0C-0305E82C3301")
        XCTAssertFalse(identifier.query.contains("3F2504E0"))
        XCTAssertTrue(identifier.redactions.contains { $0.kind == .uniqueIdentifier })

        let version = builder.request(for: "/Users/username/Library/Developer/Xcode/iOS DeviceSupport/17.4.1 (21E236)")
        XCTAssertFalse(version.query.contains("21E236"))
        XCTAssertTrue(version.redactions.contains { $0.kind == .versionName })
    }

    func testTheSearchURLIsHTTPSAndCarriesOnlyTheQuery() throws {
        let request = builder.request(for: "/Users/username/Library/Caches/com.apple.Safari", destination: .stackOverflow)
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, CommunitySearchDestination.searchHost)
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.count, 1, "Only the search text is sent")
        XCTAssertEqual(query.first?.name, "q")
        XCTAssertTrue(query.first?.value?.contains("site:stackoverflow.com") ?? false)
        XCTAssertFalse(url.absoluteString.contains("username"))
        XCTAssertTrue(request.explanation.contains(CommunitySearchDestination.searchHost))
        XCTAssertFalse(request.redactionSummary.isEmpty, "The redaction is explained before anything is sent")
    }

    func testEveryDestinationStaysOnOneHostAndNeedsAQuery() {
        for destination in CommunitySearchDestination.allCases {
            let request = builder.request(for: "/Users/username/Library/Caches/com.apple.Safari", destination: destination)
            XCTAssertEqual(request.url?.host, CommunitySearchDestination.searchHost)
            let empty = CommunitySearchRequest(
                originalPath: "/Users/username/x", genericPattern: "~/x", query: "  ", redactions: [], destination: destination
            )
            XCTAssertNil(empty.url, "An empty query opens nothing")
        }
    }

    func testTheGenericPatternIsStableForSimilarPathsOfDifferentUsers() {
        let other = CommunitySearchQueryBuilder(redactor: PathRedactor(homeDirectory: "/Users/someone-else"))
        XCTAssertEqual(
            builder.request(for: "/Users/username/Library/Application Support/Slack/Cache").genericPattern,
            other.request(for: "/Users/someone-else/Library/Application Support/Slack/Cache").genericPattern
        )
    }

    // MARK: Source links

    func testOnlyHTTPSSourceLinksAreOfferedToTheUser() {
        func source(_ url: String) -> SourceReference {
            SourceReference(
                id: UUID(), title: "Example", url: URL(string: url)!, publisher: "Example",
                tier: .officialDocumentation, retrievedAt: Date()
            )
        }
        XCTAssertTrue(source("https://developer.apple.com/example").isSafeToOpen)
        for unsafe in ["http://example.com/x", "file:///etc/passwd", "javascript:alert(1)", "https:///nohost"] {
            guard let candidate = URL(string: unsafe) else { continue }
            let reference = SourceReference(
                id: UUID(), title: "Example", url: candidate, publisher: "Example",
                tier: .officialDocumentation, retrievedAt: Date()
            )
            XCTAssertFalse(reference.isSafeToOpen, unsafe)
            XCTAssertFalse(ExternalLinkPolicy.isAllowed(candidate), unsafe)
        }
    }

    func testSourcesAreOrderedByEvidenceStrengthForDisplay() {
        let community = KnowledgeFixtures.source("Forum", tier: .singleCommunityReport, url: "https://forum.example.com/1", publisher: "Forum", attribution: "By its authors")
        let apple = KnowledgeFixtures.source("Apple", tier: .officialDocumentation, url: "https://developer.apple.com/x", publisher: "Apple")
        let entry = KnowledgeFixtures.entry("Example", pattern: "~/Library/Caches/example", maximum: .safe, sources: [community, apple])
        XCTAssertEqual(entry.sources.count, 2)
        XCTAssertEqual(entry.evidenceTier, .officialDocumentation, "Documentation outranks a community report")
        let assessment = KnowledgeAssessment(
            packIdentifier: "test", packVersion: 1,
            matches: [KnowledgeAssessment.Match(
                entry: entry, tier: entry.evidenceTier, independentSourceCount: 2, independentCommunitySourceCount: 1,
                daysSinceVerification: 1, isStale: false, macOSApplicability: .applies, applicationApplicability: .applies,
                unmetRequirements: [], matchedAncestorPath: nil, isPrimary: true
            )],
            conflicts: [], tier: .officialDocumentation, isCommunityInformed: true, isCommunityOnly: false,
            headline: "", uncertaintyExplanation: "", notes: [], tightenedSafety: false, recognizedUnknownItem: false
        )
        XCTAssertEqual(assessment.sources.first?.publisher, "Apple", "Strongest evidence is listed first")
        XCTAssertEqual(assessment.independentSourceCount, 2)
        XCTAssertEqual(assessment.independentCommunitySourceCount, 1)
    }

    // MARK: Feedback

    func testFeedbackIsStoredLocallyAndNeverExportedWithoutOptIn() async throws {
        let repository = InMemoryFeedbackRepository()
        let feedback = ClassificationFeedback(
            genericPattern: "~/Library/Application Support/SomeApp/Cache",
            ruleIdentifier: "cache.electron-app",
            category: .caches,
            safetyLevel: .lowRisk,
            verdict: .inaccurate,
            note: "This folder holds my offline documents for project Falcon",
            appVersion: "0.2.0"
        )
        try await repository.record(feedback)
        let stored = await repository.all()
        XCTAssertEqual(stored.count, 1)

        XCTAssertThrowsError(try FeedbackExport.data(for: stored, sharingEnabled: false)) { error in
            XCTAssertEqual(error as? FeedbackExportError, .sharingNotEnabled)
        }
        XCTAssertFalse(IntelligenceSettings().feedbackSharingOptIn, "Sharing is off until the user turns it on")

        let payload = try FeedbackExport.payload(for: stored, sharingEnabled: true, knowledgePackVersion: 3)
        let text = String(decoding: try FeedbackExport.data(for: stored, sharingEnabled: true), as: UTF8.self)
        XCTAssertEqual(payload.items.count, 1)
        XCTAssertFalse(text.contains("Falcon"), "Notes stay on this Mac")
        XCTAssertFalse(text.contains("/Users/"), "No path ever leaves")
        XCTAssertFalse(text.contains(NSUserName()))
        XCTAssertTrue(text.contains("~/Library/Application Support/SomeApp/Cache"))
        XCTAssertTrue(text.contains("\"month\""), "Only the month is exported, not an exact timestamp")

        try await repository.deleteAll()
        let cleared = await repository.all()
        XCTAssertTrue(cleared.isEmpty)
    }

    func testFeedbackSnapshotKeepsTheMostRecentVerdictPerPattern() {
        let older = ClassificationFeedback(
            createdAt: Date(timeIntervalSince1970: 1_000), genericPattern: "~/Widgets/cache",
            ruleIdentifier: "heuristic.unknown", category: .unknown, safetyLevel: .unknown, verdict: .accurate, appVersion: "0.2.0"
        )
        let newer = ClassificationFeedback(
            createdAt: Date(timeIntervalSince1970: 2_000), genericPattern: "~/Widgets/cache",
            ruleIdentifier: "heuristic.unknown", category: .unknown, safetyLevel: .unknown, verdict: .inaccurate, appVersion: "0.2.0"
        )
        let snapshot = FeedbackSnapshot([older, newer])
        XCTAssertEqual(snapshot.feedback(forPattern: "~/Widgets/cache")?.verdict, .inaccurate)
        XCTAssertNil(snapshot.feedback(forPattern: "~/Widgets/other"))
    }
}
