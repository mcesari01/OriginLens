import CryptoKit
import Foundation
import OriginLensCore
import OriginLensKnowledge
import OriginLensTestSupport
import XCTest

final class KnowledgePackTests: XCTestCase {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("OriginLensKnowledgeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Validation

    func testEntriesWithoutSourcesAreRejected() {
        let entry = KnowledgeEntry(
            id: UUID(), pattern: "~/Library/Caches/example", category: .caches,
            purposeSummary: "A cache.", confidence: 0.8, maximumRecommendedSafetyLevel: .safe,
            sources: [], lastVerifiedAt: now, title: "Example", contentKind: .cache
        )
        let issues = KnowledgePackValidator.validate(KnowledgeFixtures.pack([entry]), now: now)
        XCTAssertTrue(issues.contains { $0.code == .missingSources && $0.severity == .error })
        XCTAssertTrue(KnowledgeFixtures.base([entry], now: now).isEmpty, "An entry with no source is never used")
    }

    func testStackExchangeSourcesNeedLicenceAndAttribution() {
        let bare = KnowledgeFixtures.source(
            "A question about caches", tier: .singleCommunityReport,
            url: "https://stackoverflow.com/questions/123456/example", publisher: "Stack Overflow"
        )
        let attributed = KnowledgeFixtures.source(
            "A question about caches", tier: .singleCommunityReport,
            url: "https://stackoverflow.com/questions/123456/example", publisher: "Stack Overflow",
            attribution: "Stack Overflow question and answers by their authors", license: "CC BY-SA 4.0"
        )
        let missing = KnowledgePackValidator.validate(
            KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/x", maximum: .reviewRequired, sources: [bare])]), now: now
        )
        XCTAssertTrue(missing.contains { $0.code == .missingLicense })
        XCTAssertTrue(missing.contains { $0.code == .missingAttribution })

        let complete = KnowledgePackValidator.validate(
            KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/x", maximum: .reviewRequired, sources: [attributed])]), now: now
        )
        XCTAssertFalse(complete.hasErrors, complete.map(\.message).joined(separator: "; "))
    }

    func testRedditSourcesMayOnlyBeKeptAsReviewedLinks() {
        let summarized = KnowledgeFixtures.source(
            "A discussion about a cache folder", tier: .singleCommunityReport,
            url: "https://www.reddit.com/r/MacOS/comments/abc123/example/", publisher: "Reddit",
            attribution: "Reddit discussion by its authors", usage: .summarized
        )
        let issues = KnowledgePackValidator.validate(
            KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/x", maximum: .reviewRequired, sources: [summarized])]), now: now
        )
        XCTAssertTrue(issues.contains { $0.code == .redditSourceMustBeLinkOnly && $0.severity == .error })

        let linkOnly = KnowledgeFixtures.source(
            "A discussion about a cache folder", tier: .singleCommunityReport,
            url: "https://www.reddit.com/r/MacOS/comments/abc123/example/", publisher: "Reddit",
            attribution: "Reddit discussion by its authors", usage: .linkOnly
        )
        let allowed = KnowledgePackValidator.validate(
            KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/x", maximum: .reviewRequired, sources: [linkOnly])]), now: now
        )
        XCTAssertFalse(allowed.hasErrors, allowed.map(\.message).joined(separator: "; "))
        XCTAssertTrue(allowed.contains { $0.code == .linkOnlyEvidenceOnly && $0.severity == .warning })
    }

    func testCommunityEntriesCannotClaimSafeToDelete() {
        let entry = KnowledgeFixtures.entry(
            "Too confident", pattern: "~/Widgets/cache", maximum: .safe,
            sources: KnowledgeFixtures.communitySources(3)
        )
        let issues = KnowledgePackValidator.validate(KnowledgeFixtures.pack([entry]), now: now)
        XCTAssertTrue(issues.contains { $0.code == .tooPermissiveForEvidence && $0.severity == .error })
        XCTAssertTrue(KnowledgeFixtures.base([entry], now: now).isEmpty, "The entry is refused, not silently clamped")
    }

    func testUserDataEntriesCannotClaimToBeDisposable() {
        let entry = KnowledgeFixtures.entry(
            "Widget documents", pattern: "~/Widgets/documents", category: .userData, contentKind: .userData,
            maximum: .lowRisk,
            sources: [KnowledgeFixtures.source("Vendor docs", tier: .vendorDocumentation, url: "https://widgets.example.com/docs", publisher: "Widget Studio")]
        )
        let issues = KnowledgePackValidator.validate(KnowledgeFixtures.pack([entry]), now: now)
        XCTAssertTrue(issues.contains { $0.code == .tooPermissiveForContentKind && $0.severity == .error })
    }

    func testDraftsLongSummariesAndInsecureLinksAreRejected() {
        let draft = KnowledgeFixtures.entry("Draft", pattern: "~/a", status: .draft)
        let longSummary = KnowledgeFixtures.entry("Long", pattern: "~/b", purpose: String(repeating: "x", count: 500))
        let insecure = KnowledgeFixtures.entry(
            "Insecure", pattern: "~/c",
            sources: [KnowledgeFixtures.source("Docs", url: "http://example.com/docs")]
        )
        let issues = KnowledgePackValidator.validate(KnowledgeFixtures.pack([draft, longSummary, insecure]), now: now)
        XCTAssertTrue(issues.contains { $0.code == .draftEntryInPack })
        XCTAssertTrue(issues.contains { $0.code == .textTooLong })
        XCTAssertTrue(issues.contains { $0.code == .insecureSourceURL })
    }

    func testContradictoryEntriesMustBeMarkedAsDisputed() {
        let cache = KnowledgeFixtures.entry("Cache claim", pattern: "~/Widgets/store", contentKind: .cache, maximum: .reviewRequired, sources: KnowledgeFixtures.communitySources(2))
        let data = KnowledgeFixtures.entry(
            "Data claim", pattern: "~/Widgets/store", category: .userData, contentKind: .userData, maximum: .highRisk,
            sources: KnowledgeFixtures.communitySources(2, publisher: "Other", host: "other.example.com")
        )
        let undisputed = KnowledgePackValidator.validate(KnowledgeFixtures.pack([cache, data]), now: now)
        XCTAssertTrue(undisputed.contains { $0.code == .overlappingContradictoryEntries })

        let disputedCache = KnowledgeFixtures.entry("Cache claim", pattern: "~/Widgets/store", contentKind: .cache, maximum: .reviewRequired, sources: KnowledgeFixtures.communitySources(2), status: .disputed)
        let disputedData = KnowledgeFixtures.entry(
            "Data claim", pattern: "~/Widgets/store", category: .userData, contentKind: .userData, maximum: .highRisk,
            sources: KnowledgeFixtures.communitySources(2, publisher: "Other", host: "other.example.com"), status: .disputed
        )
        let disputed = KnowledgePackValidator.validate(KnowledgeFixtures.pack([disputedCache, disputedData]), now: now)
        XCTAssertFalse(disputed.hasErrors, disputed.map(\.message).joined(separator: "; "))
    }

    // MARK: Signing

    func testOnlyPacksSignedByATrustedKeyAreAccepted() throws {
        let directory = try temporaryDirectory()
        let key = Curve25519.Signing.PrivateKey()
        let otherKey = Curve25519.Signing.PrivateKey()
        let pack = KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/Widgets/cache")], version: 5)
        let trust = KnowledgeFixtures.trustPolicy(for: key)

        let signed = directory.appendingPathComponent("signed.olknowledge")
        try KnowledgeFixtures.signedPackData(pack, privateKey: key).write(to: signed)
        let loaded = try KnowledgeLoader.loadSignedPack(at: signed, trust: trust, now: now)
        XCTAssertEqual(loaded.version, 5)

        let unsigned = directory.appendingPathComponent("unsigned.olknowledge")
        try KnowledgeFixtures.unsignedPackData(pack).write(to: unsigned)
        XCTAssertThrowsError(try KnowledgeLoader.loadSignedPack(at: unsigned, trust: trust, now: now)) { error in
            XCTAssertEqual(error as? KnowledgePackError, .notSigned)
        }

        let wrongKey = directory.appendingPathComponent("wrong-key.olknowledge")
        try KnowledgeFixtures.signedPackData(pack, privateKey: otherKey).write(to: wrongKey)
        XCTAssertThrowsError(try KnowledgeLoader.loadSignedPack(at: wrongKey, trust: trust, now: now)) { error in
            XCTAssertEqual(error as? KnowledgePackError, .invalidSignature)
        }

        let unknownKeyIdentifier = directory.appendingPathComponent("unknown-key.olknowledge")
        try KnowledgeFixtures.signedPackData(pack, privateKey: key, keyIdentifier: "someone-else").write(to: unknownKeyIdentifier)
        XCTAssertThrowsError(try KnowledgeLoader.loadSignedPack(at: unknownKeyIdentifier, trust: trust, now: now)) { error in
            XCTAssertEqual(error as? KnowledgePackError, .untrustedKey("someone-else"))
        }

        XCTAssertThrowsError(try KnowledgeLoader.loadSignedPack(at: signed, trust: .none, now: now)) { error in
            XCTAssertEqual(error as? KnowledgePackError, .noTrustedKeys, "A build without a trusted key installs nothing")
        }
    }

    func testTamperedPayloadsAreRejected() throws {
        let directory = try temporaryDirectory()
        let key = Curve25519.Signing.PrivateKey()
        let pack = KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/Widgets/cache")], version: 2)
        let envelope = try KnowledgePackEnvelope.decode(try KnowledgeFixtures.signedPackData(pack, privateKey: key))

        var tamperedPack = try KnowledgePack.decode(envelope.payload)
        tamperedPack = KnowledgePack(
            identifier: tamperedPack.identifier, version: tamperedPack.version, title: "Tampered",
            createdAt: tamperedPack.createdAt, entries: tamperedPack.entries
        )
        let tampered = KnowledgePackEnvelope(
            keyIdentifier: envelope.keyIdentifier, payload: try tamperedPack.encoded(), signature: envelope.signature
        )
        let url = directory.appendingPathComponent("tampered.olknowledge")
        try tampered.encoded().write(to: url)

        XCTAssertThrowsError(try KnowledgeLoader.loadSignedPack(at: url, trust: KnowledgeFixtures.trustPolicy(for: key), now: now)) { error in
            XCTAssertEqual(error as? KnowledgePackError, .invalidSignature)
        }
    }

    func testTrustPolicyIgnoresMalformedKeyDescriptors() {
        XCTAssertTrue(KnowledgeTrustPolicy(descriptorList: "").isEmpty)
        XCTAssertTrue(KnowledgeTrustPolicy(descriptorList: "broken,also-broken:not-base64!").isEmpty)
        let key = Curve25519.Signing.PrivateKey()
        let descriptor = KnowledgePackSignature.publicKeyDescriptor(for: key, keyIdentifier: "main")
        XCTAssertEqual(KnowledgeTrustPolicy(descriptorList: descriptor).trustedKeys.count, 1)
    }

    // MARK: Installing and versions

    func testInstallingKeepsTheOldPackWhenAnythingGoesWrong() throws {
        let directory = try temporaryDirectory()
        let key = Curve25519.Signing.PrivateKey()
        let installer = KnowledgePackInstaller(directory: directory, trust: KnowledgeFixtures.trustPolicy(for: key))

        let good = directory.appendingPathComponent("v3.olknowledge")
        try KnowledgeFixtures.signedPackData(KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/Widgets/cache")], version: 3), privateKey: key).write(to: good)
        let descriptor = try installer.install(from: good, activeVersion: 1, now: now)
        XCTAssertEqual(descriptor.version, 3)
        XCTAssertTrue(installer.hasInstalledPack)
        let installedAfterSuccess = try Data(contentsOf: installer.installedURL)

        // An older pack, an invalid pack and a corrupt file must all leave the installed pack alone.
        let older = directory.appendingPathComponent("v2.olknowledge")
        try KnowledgeFixtures.signedPackData(KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/Widgets/cache")], version: 2), privateKey: key).write(to: older)
        XCTAssertThrowsError(try installer.install(from: older, activeVersion: 3, now: now)) { error in
            XCTAssertEqual(error as? KnowledgePackError, .notNewer(installed: 3, offered: 2))
        }

        let invalid = directory.appendingPathComponent("invalid.olknowledge")
        let badEntry = KnowledgeFixtures.entry("Bad", pattern: "~/Widgets/cache", maximum: .safe, sources: KnowledgeFixtures.communitySources(2))
        try KnowledgeFixtures.signedPackData(KnowledgeFixtures.pack([badEntry], version: 9), privateKey: key).write(to: invalid)
        XCTAssertThrowsError(try installer.install(from: invalid, activeVersion: 3, now: now))

        let corrupt = directory.appendingPathComponent("corrupt.olknowledge")
        try Data("not a pack".utf8).write(to: corrupt)
        XCTAssertThrowsError(try installer.install(from: corrupt, activeVersion: 3, now: now))

        XCTAssertEqual(try Data(contentsOf: installer.installedURL), installedAfterSuccess, "Failed installs never modify the active pack")

        try installer.removeInstalled()
        XCTAssertFalse(installer.hasInstalledPack)
    }

    func testPacksThatNeedANewerApplicationAreRefused() throws {
        let directory = try temporaryDirectory()
        let key = Curve25519.Signing.PrivateKey()
        let url = directory.appendingPathComponent("future.olknowledge")
        let pack = KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/Widgets/cache")], version: 4, minimumApplicationVersion: "3.0.0")
        try KnowledgeFixtures.signedPackData(pack, privateKey: key).write(to: url)

        XCTAssertThrowsError(
            try KnowledgeLoader.loadSignedPack(at: url, trust: KnowledgeFixtures.trustPolicy(for: key), applicationVersion: "0.2.0", now: now)
        ) { error in
            XCTAssertEqual(error as? KnowledgePackError, .requiresNewerApplication("3.0.0"))
        }
        XCTAssertNoThrow(
            try KnowledgeLoader.loadSignedPack(at: url, trust: KnowledgeFixtures.trustPolicy(for: key), applicationVersion: "3.1.0", now: now)
        )
    }

    func testAnInstalledPackIsOnlyUsedWhileItIsNewerThanTheBundledOne() throws {
        let directory = try temporaryDirectory()
        let key = Curve25519.Signing.PrivateKey()
        let bundled = KnowledgeLoader.loadBundled(now: now)
        let installedURL = directory.appendingPathComponent(KnowledgePackInstaller.installedFileName)

        let newer = KnowledgeFixtures.pack(
            [KnowledgeFixtures.entry("Example", pattern: "~/Widgets/cache")],
            version: bundled.base.pack.version + 1
        )
        try KnowledgeFixtures.signedPackData(newer, privateKey: key).write(to: installedURL)
        let withNewer = KnowledgeLoader.load(installedURL: installedURL, trust: KnowledgeFixtures.trustPolicy(for: key), now: now)
        XCTAssertEqual(withNewer.base.origin, .installed)
        XCTAssertEqual(withNewer.base.pack.version, bundled.base.pack.version + 1)

        let older = KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/Widgets/cache")], version: 0)
        try KnowledgeFixtures.signedPackData(older, privateKey: key).write(to: installedURL)
        let withOlder = KnowledgeLoader.load(installedURL: installedURL, trust: KnowledgeFixtures.trustPolicy(for: key), now: now)
        XCTAssertEqual(withOlder.base.origin, bundled.base.origin, "After an app update the bundled pack wins")
        XCTAssertEqual(withOlder.rejectedInstalledVersion, 0)
    }

    func testAnUnreadableInstalledPackFallsBackToTheBundledOneAndReportsWhy() throws {
        let directory = try temporaryDirectory()
        let installedURL = directory.appendingPathComponent(KnowledgePackInstaller.installedFileName)
        try Data("garbage".utf8).write(to: installedURL)

        let report = KnowledgeLoader.load(installedURL: installedURL, trust: .none, now: now)
        XCTAssertNotEqual(report.base.origin, .installed)
        XCTAssertFalse(report.failures.isEmpty)
        XCTAssertTrue(report.failures.joined().contains("built-in knowledge"), report.failures.joined())
    }

    func testPackFormatVersionsFromTheFutureAreRefused() throws {
        let json = """
        {"formatVersion": 99, "identifier": "com.example.future", "version": 1, "title": "Future",
         "createdAt": "2026-01-01", "entries": []}
        """
        let pack = try KnowledgePack.decode(Data(json.utf8))
        let issues = KnowledgePackValidator.validate(pack, now: now)
        XCTAssertTrue(issues.contains { $0.code == .unsupportedFormatVersion && $0.severity == .error })
    }

    func testPacksRoundTripThroughJSONWithReadableDates() throws {
        let pack = KnowledgeFixtures.pack([KnowledgeFixtures.entry("Example", pattern: "~/Widgets/cache")], version: 7)
        let data = try pack.encoded()
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"lastVerifiedAt\""))
        XCTAssertFalse(text.contains("\\/"), "Slashes in URLs stay readable")
        let decoded = try KnowledgePack.decode(data)
        XCTAssertEqual(decoded, pack)
    }
}
