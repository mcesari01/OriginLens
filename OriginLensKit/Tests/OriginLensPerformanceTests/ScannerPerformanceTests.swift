import Darwin
import OriginLensClassification
import OriginLensCore
import OriginLensScanner
import OriginLensTestSupport
import XCTest

/// Performance and robustness tests on synthetic trees.
///
/// Time limits are deliberately generous so the suite is stable on slower CI machines; the measured values are
/// printed for tracking. Set `ORIGINLENS_PERF_SCALE` (default 1) to grow the trees.
final class ScannerPerformanceTests: XCTestCase {
    static let scale = max(1, Int(ProcessInfo.processInfo.environment["ORIGINLENS_PERF_SCALE"] ?? "1") ?? 1)
    nonisolated(unsafe) static var largeFixture: FixtureBuilder?

    static let directoryCount = 500 * scale
    static let filesPerDirectory = 200

    override class func setUp() {
        super.setUp()
        do {
            let fixture = try FixtureBuilder(name: "Perf100k")
            for directory in 0..<directoryCount {
                let folder = fixture.path("tree/group-\(directory % 25)/folder-\(directory)")
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                for file in 0..<filesPerDirectory {
                    let descriptor = open(folder + "/file-\(file).dat", O_WRONLY | O_CREAT, 0o644)
                    if descriptor >= 0 {
                        if file % 50 == 0 { _ = write(descriptor, "x", 1) }
                        close(descriptor)
                    }
                }
            }
            largeFixture = fixture
        } catch {
            XCTFail("Could not build the performance fixture: \(error)")
        }
    }

    override class func tearDown() {
        largeFixture?.remove()
        largeFixture = nil
        super.tearDown()
    }

    func scan(_ root: URL, home: URL? = nil, cancelAfter: Duration? = nil, maximumConcurrency: Int? = nil) async throws -> (ScanResult, ScanRun, TimeInterval) {
        let classifier = ClassificationEngine.forFixture(home: home ?? root)
        let coordinator = ScanCoordinator(repository: InMemoryScanSessionRepository(), classifier: classifier, persistInterval: .seconds(1), maximumConcurrency: maximumConcurrency)
        let run = try await coordinator.prepare(scope: ScanScope(kind: .custom, rootURL: root))
        let start = Date()
        if let cancelAfter {
            Task {
                try? await Task.sleep(for: cancelAfter)
                run.cancel()
            }
        }
        let result = await run.execute()
        return (result, run, Date().timeIntervalSince(start))
    }

    func testScanOf100kFileTree() async throws {
        let fixture = try XCTUnwrap(Self.largeFixture)
        let (result, run, elapsed) = try await scan(fixture.url("tree"))
        let expectedFiles = Self.directoryCount * Self.filesPerDirectory
        print("[perf] 100k-file tree: \(result.session.summary.fileCount) files, \(run.tree.nodeCount) retained nodes in \(String(format: "%.2f", elapsed)) s")
        XCTAssertEqual(result.session.state, .completed)
        XCTAssertEqual(result.session.summary.fileCount, expectedFiles)
        XCTAssertLessThan(run.tree.nodeCount, expectedFiles / 10, "Small files are grouped instead of tracked individually")
        XCTAssertLessThan(elapsed, 30)
    }

    func testInterruptedScanStopsQuicklyAndLeavesConsistentState() async throws {
        let fixture = try XCTUnwrap(Self.largeFixture)
        let (result, run, elapsed) = try await scan(fixture.url("tree"), cancelAfter: .milliseconds(40), maximumConcurrency: 2)
        print("[perf] cancelled scan returned after \(String(format: "%.2f", elapsed)) s with \(result.session.summary.fileCount) files")
        XCTAssertEqual(result.session.state, .cancelled)
        XCTAssertLessThan(elapsed, 5)
        XCTAssertEqual(run.tree.pendingDirectoryCount, 0)
        XCTAssertLessThanOrEqual(result.session.summary.fileCount, Self.directoryCount * Self.filesPerDirectory)
        run.tree.read { reader in
            for index in stride(from: 0, to: reader.count, by: max(1, reader.count / 500)) {
                XCTAssertTrue(reader.state(of: NodeID(index)).isFinal)
            }
        }
    }

    func testDeepDirectoryStructure() async throws {
        let fixture = try FixtureBuilder(name: "PerfDeep")
        defer { fixture.remove() }
        let depth = 240
        let relative = (0..<depth).map { _ in "d" }.joined(separator: "/")
        try fixture.file("deep/" + relative + "/leaf.bin", size: 400_000)
        let (result, run, elapsed) = try await scan(fixture.url("deep"))
        print("[perf] depth \(depth): \(String(format: "%.3f", elapsed)) s")
        XCTAssertEqual(result.session.state, .completed)
        XCTAssertEqual(result.session.summary.directoryCount, depth)
        XCTAssertEqual(run.tree.search("leaf.bin").first?.depth, depth + 1)
        XCTAssertLessThan(elapsed, 10)
    }

    func testManySmallFilesInOneFolder() async throws {
        let fixture = try FixtureBuilder(name: "PerfFlat")
        defer { fixture.remove() }
        let count = 20_000 * Self.scale
        let folder = try fixture.directory("flat")
        for index in 0..<count {
            let descriptor = open(folder.path + "/item-\(index).txt", O_WRONLY | O_CREAT, 0o644)
            if descriptor >= 0 { close(descriptor) }
        }
        let (result, run, elapsed) = try await scan(folder)
        print("[perf] \(count) files in one folder: \(String(format: "%.3f", elapsed)) s")
        XCTAssertEqual(result.session.summary.fileCount, count)
        XCTAssertLessThanOrEqual(run.tree.nodeCount, 4)
        XCTAssertLessThan(elapsed, 10)
    }

    func testFewVeryLargeFiles() async throws {
        let fixture = try FixtureBuilder(name: "PerfLarge")
        defer { fixture.remove() }
        let size = 50 * 1_073_741_824
        for index in 0..<4 {
            try fixture.file("large/disk-\(index).img", size: size, sparse: true)
        }
        let (result, run, elapsed) = try await scan(fixture.url("large"))
        XCTAssertEqual(result.session.summary.logicalBytes, Int64(size) * 4)
        XCTAssertLessThan(result.session.summary.allocatedBytes, 100_000_000, "Sparse files report their real allocation")
        XCTAssertEqual(run.tree.search("disk-").count, 4, "Large files are always retained individually")
        XCTAssertLessThan(elapsed, 2)
    }

    func testPermissionFailuresDoNotStopTheScan() async throws {
        let fixture = try FixtureBuilder(name: "PerfPermissions")
        defer { fixture.remove() }
        let count = 300
        for index in 0..<count {
            try fixture.file("locked/folder-\(index)/secret.txt", size: 10)
            try fixture.makeUnreadable("locked/folder-\(index)")
        }
        try fixture.file("locked/readable/visible.bin", size: 500_000)
        let (result, _, elapsed) = try await scan(fixture.url("locked"))
        XCTAssertEqual(result.session.state, .completed)
        XCTAssertEqual(result.session.summary.issueCounts["permissionDenied"], count)
        XCTAssertLessThanOrEqual(result.issues.filter { $0.kind == .permissionDenied }.count, 250, "Issue samples are bounded")
        XCTAssertGreaterThanOrEqual(result.session.summary.allocatedBytes, 500_000)
        XCTAssertLessThan(elapsed, 5)
    }

    func testSymlinkHeavyStructuresAndLoopsTerminate() async throws {
        let fixture = try FixtureBuilder(name: "PerfLinks")
        defer { fixture.remove() }
        try fixture.file("links/real/data.bin", size: 300_000)
        for index in 0..<2_000 {
            try fixture.symbolicLink("links/many/link-\(index)", destination: index % 2 == 0 ? "../real" : "/")
        }
        try fixture.symbolicLink("links/loop-self", destination: ".")
        try fixture.symbolicLink("links/loop-parent", destination: "..")
        try fixture.symbolicLink("links/a", destination: "b")
        try fixture.symbolicLink("links/b", destination: "a")
        let (result, _, elapsed) = try await scan(fixture.url("links"))
        XCTAssertEqual(result.session.state, .completed)
        XCTAssertEqual(result.session.summary.issueCounts["symbolicLinkNotFollowed"], 2_004)
        XCTAssertLessThan(result.session.summary.allocatedBytes, 2_000_000, "Linked content is never counted")
        XCTAssertLessThan(elapsed, 5)
    }

    func testClassificationThroughput() {
        let engine = ClassificationEngine(homeDirectory: URL(fileURLWithPath: "/Users/perf"))
        let parent = engine.location(for: "/Users/perf/Library/Caches")
        let filter = engine.catalog.childRuleFilter(for: parent)
        let names = (0..<2_000).map { "com.example.app-\($0).\(["db", "log", "png", "json", "dmg"][$0 % 5])" }
        let contexts = names.map { name in
            ClassificationContext(location: parent.appending(name, homeComponents: engine.homeComponents), name: name, kind: .file, logicalSize: 4_096, allocatedSize: 4_096)
        }
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(options: options) {
            for context in contexts {
                _ = engine.classify(context, filter: filter)
            }
        }
    }
}
