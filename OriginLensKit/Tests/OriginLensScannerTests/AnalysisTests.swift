import OriginLensClassification
import OriginLensCore
@testable import OriginLensScanner
import OriginLensTestSupport
import XCTest

final class SuggestionEngineTests: XCTestCase {
    var fixture: FixtureBuilder!
    var sample: SampleHome!
    var classifier: ClassificationEngine!
    var tree: ScanTree!

    override func setUp() async throws {
        fixture = try FixtureBuilder(name: "Suggestions")
        sample = try SampleHome.build(in: fixture)
        classifier = ClassificationEngine.forFixture(home: sample.home)
        let coordinator = ScanCoordinator(repository: InMemoryScanSessionRepository(), classifier: classifier)
        let run = try await coordinator.prepare(scope: ScanScope(kind: .home, rootURL: sample.home))
        _ = await run.execute()
        tree = run.tree
    }

    override func tearDown() {
        fixture.remove()
    }

    let options = SuggestionOptions(minimumSize: 1_000_000, largeImportantThreshold: 2_500_000, unknownFileThreshold: 10_000_000, unknownDirectoryThreshold: 1_000_000_000)

    func candidates() -> [String: CleanupCandidate] {
        let inventory = FakeApplicationInventory(installed: ["com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome"])
        let list = SuggestionEngine(classifier: classifier, inventory: inventory).candidates(in: tree, options: options)
        return Dictionary(list.map { ($0.url.path.replacingOccurrences(of: sample.home.path + "/", with: ""), $0) }, uniquingKeysWith: { a, _ in a })
    }

    func testGroupsCommonCleanupOpportunities() {
        let found = candidates()
        XCTAssertEqual(found[SampleHome.Path.safariCache]?.group, .safeCleanup)
        XCTAssertEqual(found[SampleHome.Path.safariCache]?.safetyLevel, .safe)
        XCTAssertEqual(found[SampleHome.Path.chromeCache]?.group, .safeCleanup)
        XCTAssertEqual(found[SampleHome.Path.logs]?.group, .safeCleanup)
        XCTAssertEqual(found[SampleHome.Path.activeCache]?.safetyLevel, .lowRisk, "Recently modified caches are not called safe")
        XCTAssertTrue(found[SampleHome.Path.activeCache]?.appearsActivelyUsed ?? false)
        XCTAssertEqual(found[SampleHome.Path.nodeModules]?.group, .developerArtifacts)
        XCTAssertEqual(found[SampleHome.Path.pods]?.group, .developerArtifacts)
        XCTAssertEqual(found[SampleHome.Path.cargoTarget]?.group, .developerArtifacts)
        XCTAssertEqual(found[SampleHome.Path.derivedDataProject]?.group, .developerArtifacts, "DerivedData is suggested per project")
        XCTAssertNil(found[SampleHome.Path.derivedData])
        XCTAssertEqual(found[SampleHome.Path.installer]?.group, .reviewRecommended)
        XCTAssertEqual(found[SampleHome.Path.archive]?.group, .reviewRecommended)
        XCTAssertEqual(found[SampleHome.Path.downloadedPDF]?.group, .reviewRecommended)
        XCTAssertEqual(found[SampleHome.Path.unknownLarge]?.group, .unknownItems)
        XCTAssertEqual(found[SampleHome.Path.virtualMachine]?.group, .largeButImportant)
    }

    func testNeverSuggestsProtectedPersonalOrTrashItems() {
        let found = candidates()
        for relative in [SampleHome.Path.sshKey, ".ssh", SampleHome.Path.keychain, "Library/Keychains", SampleHome.Path.preferences, "Library/Preferences", SampleHome.Path.trashItem, SampleHome.Path.document, "Library", "Documents", "Downloads", ""] {
            XCTAssertNil(found[relative], "\(relative) must not be suggested")
        }
        for candidate in found.values {
            XCTAssertNotEqual(candidate.safetyLevel, .protected)
            XCTAssertFalse(candidate.classification.explanation.isEmpty)
            XCTAssertFalse(candidate.classification.evidence.isEmpty)
        }
    }

    func testEveryRecommendationCarriesReasoningConfidenceAndRisk() {
        for candidate in candidates().values {
            XCTAssertFalse(candidate.classification.ruleIdentifier.isEmpty)
            XCTAssertTrue((0...1).contains(candidate.classification.confidence))
            XCTAssertTrue((0...1).contains(candidate.classification.riskScore))
        }
    }

    func testNonOverlappingTotalDoesNotDoubleCountNestedCandidates() {
        let make = { (path: String, bytes: Int64) in
            CleanupCandidate(
                nodeID: nil, url: URL(fileURLWithPath: path), name: path, kind: .directory, allocatedBytes: bytes, logicalBytes: bytes,
                classification: ClassificationResult(category: .caches, safetyLevel: .lowRisk, confidence: 1, riskScore: 0, explanation: "", evidence: [], recommendedAction: .moveToTrash, ruleIdentifier: "x"),
                group: .safeCleanup, modifiedAt: nil, accessedAt: nil, appearsActivelyUsed: false
            )
        }
        let total = SuggestionEngine.nonOverlappingBytes(of: [make("/a", 100), make("/a/b", 60), make("/c", 5), make("/ab", 7)])
        XCTAssertEqual(total, 112)
    }
}

final class DuplicateDetectorTests: XCTestCase {
    var fixture: FixtureBuilder!

    override func setUpWithError() throws {
        fixture = try FixtureBuilder(name: "Duplicates")
    }

    override func tearDown() {
        fixture.remove()
    }

    func candidate(_ relative: String) throws -> DuplicateCandidateFile {
        let entry = try XCTUnwrap(lstatEntry(atPath: fixture.path(relative)))
        return DuplicateCandidateFile(
            path: fixture.path(relative), logicalSize: entry.logicalSize, allocatedSize: entry.allocatedSize,
            modified: entry.modified, fileIdentifier: entry.fileIdentifier, isInSensitiveLocation: relative.contains(".app/")
        )
    }

    func testFindsIdenticalFilesAndIgnoresLookalikes() async throws {
        let size = 300_000
        try fixture.file("a/photo.jpg", pattern: 7, size: size, modified: FixtureBuilder.daysAgo(30))
        try fixture.file("b/photo copy.jpg", pattern: 7, size: size, modified: FixtureBuilder.daysAgo(2))
        try fixture.file("c/photo (2).jpg", pattern: 7, size: size)
        try fixture.file("d/other.jpg", pattern: 9, size: size)
        // Same size, same first and last bytes, different middle: partial hashes match, full hashes do not.
        var tricky = try Data(contentsOf: fixture.url("a/photo.jpg"))
        tricky[size / 2] ^= 0xFF
        try fixture.file("e/tricky.jpg", contents: tricky)
        try fixture.hardLink("f/hard-link.jpg", to: "d/other.jpg")
        try fixture.file("g/Tool.app/Contents/Resources/photo.jpg", pattern: 7, size: size)

        let files = try ["a/photo.jpg", "b/photo copy.jpg", "c/photo (2).jpg", "d/other.jpg", "e/tricky.jpg", "f/hard-link.jpg", "g/Tool.app/Contents/Resources/photo.jpg"].map(candidate)
        let cache = InMemoryFileHashCache()
        let detector = DuplicateDetector(hashCache: cache, options: DuplicateScanOptions(minimumFileSize: 1_000, partialHashBytes: 4_096, maximumConcurrentHashes: 3))
        let stages = LockedValue<[DuplicateScanProgress.Stage]>([])
        let groups = try await detector.findDuplicates(among: files) { progress in
            stages.mutate { if $0.last != progress.stage { $0.append(progress.stage) } }
        }

        XCTAssertEqual(groups.count, 1, "Hard links to one file are not duplicates, and look-alike files are not either")
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.copyCount, 4)
        XCTAssertEqual(group.physicalCopyCount, 4)
        XCTAssertEqual(group.reclaimableBytes, Int64(size * 3))
        XCTAssertEqual(group.oldestCopy?.url.lastPathComponent, "photo.jpg")
        XCTAssertTrue(group.containsSensitiveLocations)
        XCTAssertFalse(group.copies.contains { $0.url.lastPathComponent == "tricky.jpg" })
        XCTAssertTrue(stages.value.contains(.partialHashing))
        XCTAssertTrue(stages.value.contains(.fullHashing))
        XCTAssertEqual(stages.value.last, .finished)

        let cached = try await cache.records(forPaths: [fixture.path("a/photo.jpg")])
        XCTAssertNotNil(cached[fixture.path("a/photo.jpg")]?.fullHash, "Hashes are cached for later analyses")

        // A second run reuses cached hashes and produces the same result.
        let again = try await detector.findDuplicates(among: files)
        XCTAssertEqual(again.map(\.id), groups.map(\.id))
    }

    func testChangedFilesAreSkippedInsteadOfMisreported() async throws {
        try fixture.file("x/one.bin", pattern: 1, size: 50_000)
        try fixture.file("x/two.bin", pattern: 1, size: 50_000)
        var files = try ["x/one.bin", "x/two.bin"].map(candidate)
        files[1].fileIdentifier = 999_999_999
        let detector = DuplicateDetector(hashCache: InMemoryFileHashCache(), options: DuplicateScanOptions(minimumFileSize: 1_000))
        let groups = try await detector.findDuplicates(among: files)
        XCTAssertTrue(groups.isEmpty)
    }

    func testCandidatesFromTreeExcludeProtectedTrashAndSmallFiles() async throws {
        let sampleFixture = try FixtureBuilder(name: "DuplicateTree")
        defer { sampleFixture.remove() }
        let sample = try SampleHome.build(in: sampleFixture)
        try sampleFixture.file("home/Downloads/copy-of-keychain.bin", pattern: 3, size: 2_000_000)
        let classifier = ClassificationEngine.forFixture(home: sample.home)
        let run = try await ScanCoordinator(repository: InMemoryScanSessionRepository(), classifier: classifier).prepare(scope: ScanScope(kind: .home, rootURL: sample.home))
        _ = await run.execute()
        let files = DuplicateDetector.candidateFiles(in: run.tree, catalog: classifier.catalog, options: DuplicateScanOptions(minimumFileSize: 1_000_000))
        let paths = files.map(\.path)
        XCTAssertFalse(paths.contains { $0.contains("/Keychains/") })
        XCTAssertFalse(paths.contains { $0.contains("/.Trash/") })
        XCTAssertTrue(paths.contains { $0.hasSuffix("copy-of-keychain.bin") })
        XCTAssertTrue(files.allSatisfy { $0.logicalSize >= 1_000_000 })
        XCTAssertTrue(files.first { $0.path.contains("Sample.app") }?.isInSensitiveLocation ?? false)
    }
}

final class PermissionAndMetadataTests: XCTestCase {
    var fixture: FixtureBuilder!

    override func setUpWithError() throws {
        fixture = try FixtureBuilder(name: "Permissions")
    }

    override func tearDown() {
        fixture.remove()
    }

    func testUnsandboxedAccessIsUnrestricted() throws {
        let manager = PermissionManager(store: InMemoryBookmarkStore(), isSandboxed: false, homeDirectory: fixture.root)
        XCTAssertEqual(manager.access(for: fixture.root), .unrestricted)
        let token = try manager.beginAccess(to: fixture.root)
        token.end()
    }

    func testSandboxedAccessRequiresAGrantCoveringTheFolder() throws {
        let store = InMemoryBookmarkStore()
        let manager = PermissionManager(store: store, isSandboxed: true, homeDirectory: fixture.root)
        let target = try fixture.directory("home/Downloads")
        XCTAssertEqual(manager.access(for: target), .needsUserSelection)
        XCTAssertThrowsError(try manager.beginAccess(to: target))

        try manager.rememberAccess(to: fixture.url("home"))
        XCTAssertEqual(manager.access(for: target), .granted(bookmarkPath: fixture.path("home")))
        XCTAssertEqual(manager.access(for: fixture.url("elsewhere")), .needsUserSelection)
        XCTAssertEqual(manager.permissionState().bookmarkedFolders, [fixture.path("home")])

        manager.revokeAccess(toPath: fixture.path("home"))
        XCTAssertEqual(manager.access(for: target), .needsUserSelection)
    }

    func testFullDiskAccessProbe() throws {
        XCTAssertEqual(FullDiskAccessProbe.status(homeDirectory: fixture.url("empty-home")), .notDetermined)
        try fixture.directory("readable-home/Library/Safari")
        XCTAssertEqual(FullDiskAccessProbe.status(homeDirectory: fixture.url("readable-home")), .granted)
        try fixture.directory("denied-home/Library/Mail")
        try fixture.makeUnreadable("denied-home/Library/Mail")
        XCTAssertEqual(FullDiskAccessProbe.status(homeDirectory: fixture.url("denied-home")), .denied)
    }

    func testDeepMetadataReadsAttributesNotContents() throws {
        let url = try fixture.file("Downloads/tool.zip", size: 2_048)
        let quarantine = "0083;66f1c2a0;Safari;F2C1A3B4-0000-0000-0000-000000000000"
        XCTAssertEqual(setxattr(url.path, "com.apple.quarantine", quarantine, quarantine.utf8.count, 0, 0), 0)
        let whereFrom = try PropertyListSerialization.data(fromPropertyList: ["https://downloads.example.org/tool.zip"], format: .binary, options: 0)
        XCTAssertEqual(whereFrom.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, whereFrom.count, 0, 0) }, 0)
        try fixture.symbolicLink("Downloads/link", destination: "tool.zip")

        let metadata = MetadataCollector().deepMetadata(for: url)
        XCTAssertEqual(metadata.quarantineAgent, "Safari")
        XCTAssertNotNil(metadata.quarantineDate)
        XCTAssertEqual(metadata.downloadSources, ["https://downloads.example.org/tool.zip"])
        XCTAssertEqual(metadata.permissions, "rw-r--r--")
        XCTAssertEqual(metadata.linkCount, 1)
        XCTAssertTrue(metadata.extendedAttributeNames.contains("com.apple.quarantine"))
        XCTAssertNotNil(metadata.ownerName)

        let link = MetadataCollector().deepMetadata(for: fixture.url("Downloads/link"))
        XCTAssertTrue(link.isSymbolicLink)
        XCTAssertEqual(link.symbolicLinkDestination, "tool.zip")
        XCTAssertNil(link.quarantineAgent, "Attributes of the link itself are read, never the destination's")

        XCTAssertNotNil(MetadataCollector().volumeInfo(for: fixture.root)?.totalCapacity)
    }

    func testInstalledApplicationsInventoryReadsBundles() throws {
        let app = try fixture.directory("Applications/Example Tool.app/Contents")
        let plist: [String: Any] = ["CFBundleIdentifier": "org.example.tool", "CFBundleName": "Example Tool", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        let inventory = InstalledApplicationsInventory(folders: [fixture.url("Applications")], runningBundleIdentifiers: { ["org.example.tool"] })
        XCTAssertTrue(inventory.isInstalled(bundleIdentifier: "ORG.example.tool"))
        XCTAssertTrue(inventory.isRunning(bundleIdentifier: "org.example.tool"))
        XCTAssertEqual(inventory.applicationName(bundleIdentifier: "org.example.tool"), "Example Tool")
        XCTAssertEqual(inventory.installedApplicationNames(), ["Example Tool"])
    }
}
