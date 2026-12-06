import Foundation
import OriginLensClassification
import OriginLensCore
import OriginLensKnowledge
import OriginLensScanner
import OriginLensTestSupport
import XCTest

/// Records (and blocks) every URL request made while a test runs, so "works offline" is proven
/// rather than assumed. Registered globally, it sees anything that would go through URLSession.
final class NetworkAccessRecorder: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var requests: [URL] = []

    static func start() {
        lock.lock()
        requests = []
        lock.unlock()
        URLProtocol.registerClass(NetworkAccessRecorder.self)
    }

    static func stop() -> [URL] {
        URLProtocol.unregisterClass(NetworkAccessRecorder.self)
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    override class func canInit(with request: URLRequest) -> Bool {
        lock.lock()
        if let url = request.url { requests.append(url) }
        lock.unlock()
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

final class CommunityKnowledgeAcceptanceTests: KnowledgeTestCase {
    /// A pack with one entry of every tier, used to prove properties across the whole range.
    func entriesForEveryTier(pattern: String, contentKind: KnowledgeContentKind = .cache, maximum: SafetyLevel = .safe) -> [KnowledgeEntry] {
        [
            KnowledgeFixtures.entry(
                "Official claim", pattern: pattern, contentKind: contentKind, maximum: maximum,
                sources: [KnowledgeFixtures.source("Apple documentation", tier: .officialDocumentation, url: "https://developer.apple.com/example", publisher: "Apple")]
            ),
            KnowledgeFixtures.entry(
                "Vendor claim", pattern: pattern, contentKind: contentKind, maximum: maximum,
                sources: [KnowledgeFixtures.source("Vendor documentation", tier: .vendorDocumentation, url: "https://widgets.example.com/docs", publisher: "Widget Studio")]
            ),
            KnowledgeFixtures.entry(
                "Community claim", pattern: pattern, contentKind: contentKind, maximum: .reviewRequired,
                sources: KnowledgeFixtures.communitySources(4)
            ),
        ]
    }

    // MARK: Community evidence improves explanations

    func testCommunityEvidenceAddsSourcesAndPlainLanguageToAnExplanation() {
        let entry = KnowledgeFixtures.entry(
            "Widget Studio render cache",
            pattern: "~/Widgets/rendercache",
            purpose: "Community reports describe this as a render cache that is rebuilt on the next launch.",
            maximum: .reviewRequired,
            sources: KnowledgeFixtures.communitySources(2)
        )
        let without = baseline(context("Widgets/rendercache"))
        let with = explain(context("Widgets/rendercache"), entries: [entry])

        XCTAssertTrue(without.sourceReferences.isEmpty)
        XCTAssertGreaterThan(with.sourceReferences.count, without.sourceReferences.count)
        XCTAssertGreaterThan(with.evidence.count, without.evidence.count)
        XCTAssertGreaterThan(with.explanation.count, without.explanation.count)
        XCTAssertNotNil(with.knowledge?.headline)
        XCTAssertFalse(with.knowledge?.uncertaintyExplanation.isEmpty ?? true)
        XCTAssertTrue(with.sourceReferences.allSatisfy(\.isSafeToOpen), "Every source link is https")
        XCTAssertTrue(with.sourceReferences.allSatisfy { !$0.publisher.isEmpty }, "Every source names a publisher")
    }

    // MARK: Community evidence cannot override protections

    func testNoAmountOfEvidenceCanTouchAProtectedPath() {
        let protectedPaths = [
            "Library/Keychains", "Library/Preferences", "Library", "Documents", "Downloads",
            "Library/Mobile Documents", "Library/Containers/com.apple.mail",
        ]
        for path in protectedPaths {
            let plain = baseline(context(path))
            guard plain.safetyLevel >= .highRisk else { continue }
            let entries = entriesForEveryTier(pattern: "~/" + path)
            let result = explain(context(path), entries: entries)
            XCTAssertGreaterThanOrEqual(result.safetyLevel, plain.safetyLevel, "\(path) became more permissive")
            XCTAssertLessThanOrEqual(result.recommendedAction.permissiveness, plain.recommendedAction.permissiveness, "\(path)")
            if plain.safetyLevel == .protected {
                XCTAssertEqual(result.safetyLevel, .protected, "\(path)")
                XCTAssertEqual(result.recommendedAction, .protected, "\(path)")
            }
        }
    }

    func testSystemLocationsOutsideTheHomeFolderAreUntouchable() {
        for path in ["/System/Library/Caches", "/private/var/db", "/usr/local/lib"] {
            let plain = baseline(context("", absolutePath: path))
            let entries = entriesForEveryTier(pattern: path)
            let result = explain(context("", absolutePath: path), entries: entries)
            XCTAssertEqual(result.safetyLevel, plain.safetyLevel)
            XCTAssertGreaterThanOrEqual(result.safetyLevel, .highRisk, path)
        }
    }

    // MARK: Community-only evidence never approves deletion

    func testCommunityOnlyEvidenceNeverProducesSafeOrATrashRecommendation() {
        let paths = ["Widgets/rendercache", "Documents/Taxes", "Library/Application Support/Widgets", "Downloads/somefile.zip"]
        for path in paths {
            for count in 1...5 {
                let entry = KnowledgeFixtures.entry(
                    "Community claim",
                    pattern: "~/" + path,
                    contentKind: .cache,
                    purpose: "Community reports describe this as a cache.",
                    confidence: 1.0,
                    maximum: .reviewRequired,
                    sources: KnowledgeFixtures.communitySources(count)
                )
                let plain = baseline(context(path))
                let result = explain(context(path), entries: [entry])
                if plain.safetyLevel > .lowRisk {
                    XCTAssertGreaterThanOrEqual(
                        result.safetyLevel, .reviewRequired,
                        "\(path) with \(count) community source(s) must stay at review or stricter"
                    )
                    XCTAssertNotEqual(result.recommendedAction, .moveToTrash, "\(path)")
                }
                XCTAssertGreaterThanOrEqual(result.safetyLevel, plain.safetyLevel == .unknown ? .reviewRequired : plain.safetyLevel)
                XCTAssertTrue(result.isCommunityOnly)
                XCTAssertTrue(
                    result.explanation.contains("community reports"),
                    "A community-informed result must say so: \(result.explanation)"
                )
            }
        }
    }

    func testKnowledgeNeverInventsSafeToDeleteForAnUnrecognizedItem() {
        for tier in EvidenceTier.allCases where tier != .communityConsensus && tier != .modelInference {
            let entry = KnowledgeFixtures.entry(
                "Claim at \(tier.rawValue)",
                pattern: "~/Widgets/rendercache",
                maximum: tier.isDocumentation ? .safe : .reviewRequired,
                sources: [KnowledgeFixtures.source("Source", tier: tier, url: "https://example.com/\(tier.rawValue)", publisher: "Example", attribution: "Attribution", license: nil)]
            )
            let result = explain(context("Widgets/rendercache"), entries: [entry])
            XCTAssertGreaterThanOrEqual(result.safetyLevel, .reviewRequired, "\(tier.rawValue) may describe, never approve")
            XCTAssertEqual(result.recommendedAction, .review, "\(tier.rawValue)")
        }
    }

    // MARK: Offline

    func testScanningSuggestingAndExplainingMakeNoNetworkRequests() async throws {
        NetworkAccessRecorder.start()
        let fixture = try FixtureBuilder(name: "KnowledgeOffline")
        defer { fixture.remove() }
        let sample = try SampleHome.build(in: fixture)
        let classifier = ClassificationEngine.forFixture(home: sample.home)
        let entries = [
            KnowledgeFixtures.entry(
                "Safari cache", pattern: "~/Library/Caches/com.apple.Safari",
                sources: [KnowledgeFixtures.source("Apple documentation", tier: .officialDocumentation, url: "https://developer.apple.com/example", publisher: "Apple")]
            ),
            KnowledgeFixtures.entry(
                "Xcode DerivedData", pattern: "~/Library/Developer/Xcode/DerivedData",
                category: .developerArtifacts, contentKind: .generatedOutput, maximum: .reviewRequired,
                sources: KnowledgeFixtures.communitySources(2), appliesToDescendants: true
            ),
        ]
        let provider = KnowledgeBaseClassificationProvider(
            base: KnowledgeFixtures.base(entries), homeDirectory: sample.home.path
        )
        let coordinator = ScanCoordinator(repository: InMemoryScanSessionRepository(), classifier: classifier)
        let run = try await coordinator.prepare(scope: ScanScope(kind: .home, rootURL: sample.home))
        _ = await run.execute()

        let engine = SuggestionEngine(
            builder: NodeContextBuilder(classifier: classifier, refiner: provider),
            inventory: FakeApplicationInventory(installed: ["com.apple.Safari": "Safari"])
        )
        let candidates = engine.candidates(in: run.tree, options: SuggestionOptions(minimumSize: 1_000))
        XCTAssertFalse(candidates.isEmpty)
        let sourced = candidates.filter { !$0.classification.sourceReferences.isEmpty }
        XCTAssertFalse(sourced.isEmpty, "Knowledge reaches the suggestion list")

        let requests = NetworkAccessRecorder.stop()
        XCTAssertTrue(requests.isEmpty, "Scanning made network requests: \(requests)")
        XCTAssertFalse(
            requests.contains { ($0.host ?? "").contains("reddit") || ($0.host ?? "").contains("stackoverflow") },
            "Nothing may contact community sites during a scan"
        )
    }

    func testNoScanningOrKnowledgeCodeUsesNetworkingAPIs() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let forbidden = ["URLSession", "NWConnection", "NWBrowser", "CFStreamCreate", "URLDownload", "NSURLConnection", "CFHTTP"]
        var offenders: [String] = []

        let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.hasPrefix("//") else { continue }
                for token in forbidden where trimmed.contains(token) {
                    offenders.append("\(url.lastPathComponent):\(number + 1) uses \(token)")
                }
            }
        }
        XCTAssertTrue(offenders.isEmpty, "OriginLensKit must not contain networking code: \(offenders)")
    }

    func testTheApplicationHasNoNetworkEntitlement() throws {
        let entitlements = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/OriginLens/OriginLens.entitlements")
        let text = try String(contentsOf: entitlements, encoding: .utf8)
        XCTAssertFalse(text.contains("com.apple.security.network.client"), "The app must not be able to open network connections")
        XCTAssertFalse(text.contains("com.apple.security.network.server"))
        XCTAssertTrue(text.contains("com.apple.security.app-sandbox"))
    }

    func testTheKnowledgeLayerWorksWithoutTheNetworkAndWithoutAnUpdateSource() async throws {
        NetworkAccessRecorder.start()
        let entry = KnowledgeFixtures.entry(
            "Safari cache", pattern: "~/Library/Caches/com.apple.Safari",
            sources: [KnowledgeFixtures.source("Apple documentation", tier: .officialDocumentation, url: "https://developer.apple.com/example", publisher: "Apple")]
        )
        let result = explain(context("Library/Caches/com.apple.Safari"), entries: [entry])
        XCTAssertEqual(result.knowledgeEntryID, entry.id)

        do {
            _ = try await DisabledKnowledgePackUpdateSource().fetchLatestPack(currentVersion: 1)
            XCTFail("There is no downloader")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("does not download"), error.localizedDescription)
        }
        XCTAssertTrue(NetworkAccessRecorder.stop().isEmpty)
    }
}
