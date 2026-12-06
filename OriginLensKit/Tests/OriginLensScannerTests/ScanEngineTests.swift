import OriginLensClassification
import OriginLensCore
@testable import OriginLensScanner
import OriginLensTestSupport
import XCTest

/// Wraps an enumerator and slows it down so tests can observe incremental results and cancel mid-scan.
struct SlowEnumerator: FileEnumerator {
    let base = BulkFileEnumerator()
    let delay: TimeInterval

    func listDirectory(atPath path: String, expected: FileSystemIdentity?, _ body: (RawEntry) -> Void) throws(ListingError) -> FileSystemIdentity {
        Thread.sleep(forTimeInterval: delay)
        return try base.listDirectory(atPath: path, expected: expected, body)
    }
}

final class ScanEngineTests: XCTestCase {
    var fixture: FixtureBuilder!
    var sample: SampleHome!
    var classifier: ClassificationEngine!

    override func setUpWithError() throws {
        fixture = try FixtureBuilder(name: "Scan")
        sample = try SampleHome.build(in: fixture)
        classifier = ClassificationEngine.forFixture(home: sample.home)
    }

    override func tearDown() {
        fixture.remove()
        fixture = nil
    }

    func scan(
        root: URL? = nil,
        scope configure: (inout ScanScope) -> Void = { _ in },
        enumerator: any FileEnumerator = BulkFileEnumerator(),
        repository: any ScanSessionRepository = InMemoryScanSessionRepository()
    ) async throws -> (ScanRun, ScanResult) {
        var scope = ScanScope(kind: .home, rootURL: root ?? sample.home)
        configure(&scope)
        let coordinator = ScanCoordinator(repository: repository, classifier: classifier, enumerator: enumerator, persistInterval: .milliseconds(20))
        let run = try await coordinator.prepare(scope: scope)
        return (run, await run.execute())
    }

    /// Independent computation: every regular file below `root`, hard links counted once, links not followed.
    static func independentTotals(of root: URL) throws -> (allocated: Int64, files: Int) {
        var seen = Set<UInt64>()
        var allocated: Int64 = 0
        var files = 0
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileIdentifierKey]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) { _, _ in true }!
        while let url = enumerator.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true {
                files += 1
                continue
            }
            guard values.isRegularFile == true else { continue }
            files += 1
            if let identifier = values.fileIdentifier, !seen.insert(identifier).inserted { continue }
            allocated += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return (allocated, files)
    }

    func node(_ run: ScanRun, _ relative: String) -> FileNode? {
        run.tree.nodeID(forPath: sample.home.appendingPathComponent(relative).path).flatMap { run.tree.node($0) }
    }

    func ruleID(_ node: FileNode?) -> String? {
        node.flatMap { classifier.catalog.rule(at: $0.compactClassification.ruleIndex)?.id }
    }

    func testHomeScanTotalsMatchTheFileSystem() async throws {
        let (run, result) = try await scan()
        XCTAssertEqual(result.session.state, .completed)
        XCTAssertTrue(run.tree.isComplete)

        let expected = try Self.independentTotals(of: sample.home)
        XCTAssertEqual(result.session.summary.allocatedBytes, expected.allocated)
        XCTAssertEqual(result.session.summary.fileCount, expected.files)
    }

    func testCommonLocationsAreClassified() async throws {
        let (run, _) = try await scan()
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.safariCache)), "cache.safari")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.chromeCache)), "cache.chromium-browsers")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.logs)), "logs.user")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.derivedData)), "dev.xcode.derived-data")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.derivedDataProject)), "dev.xcode.derived-data.project")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.nodeModules)), "dev.node-modules.project")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.pods)), "dev.cocoapods.pods")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.cargoTarget)), "dev.build.rust-maven")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.virtualEnvironment)), "dev.python.virtualenv", "Refined after listing found pyvenv.cfg")
        XCTAssertEqual(ruleID(node(run, SampleHome.Path.installer)), "installer.downloads")
        XCTAssertEqual(node(run, SampleHome.Path.keychain)?.safetyLevel, .protected)
        XCTAssertEqual(node(run, "Library")?.safetyLevel, .protected)
        XCTAssertTrue(node(run, SampleHome.Path.virtualMachine)?.kind == .package)
        XCTAssertTrue(node(run, "Projects/web-app")?.flags.contains(.containsSourceControl) ?? false)
        XCTAssertTrue(node(run, "")?.flags.contains(.containsSensitiveItems) ?? false, "Credentials below the root propagate upwards")
    }

    func testSymbolicLinksOutsideScopeAreRecordedButNotFollowed() async throws {
        let (run, result) = try await scan()
        let link = try XCTUnwrap(node(run, SampleHome.Path.linkOutside))
        XCTAssertEqual(link.kind, .symbolicLink)
        XCTAssertEqual(link.scanState, .skipped)
        XCTAssertLessThan(link.allocatedByteSize ?? 0, 8_000_000)
        XCTAssertNil(run.tree.search("secret.bin").first, "Nothing outside the scope may appear in results")
        XCTAssertGreaterThanOrEqual(result.session.summary.issueCounts["symbolicLinkNotFollowed"] ?? 0, 2)
    }

    func testHardLinksAreCountedOnce() async throws {
        let (run, _) = try await scan()
        let folder = try XCTUnwrap(node(run, "HardLinks"))
        let original = try XCTUnwrap(lstatEntry(atPath: sample.home.appendingPathComponent(SampleHome.Path.hardLinkA).path))
        XCTAssertEqual(folder.allocatedByteSize, original.allocatedSize)
        XCTAssertEqual(folder.fileCount, 2)
    }

    func testUnreadableFoldersAreReportedNotFatal() async throws {
        let (run, result) = try await scan()
        let unreadable = try XCTUnwrap(node(run, SampleHome.Path.unreadable))
        XCTAssertEqual(unreadable.scanState, .inaccessible)
        XCTAssertEqual(result.session.state, .completed)
        XCTAssertTrue(result.issues.contains { $0.kind == .permissionDenied && $0.path.hasSuffix("/Private") })
        XCTAssertEqual(result.session.summary.issueCount, 1)
    }

    func testScopeBoundariesAndSubfolderScansKeepClassification() async throws {
        let root = sample.home.appendingPathComponent("Library/Caches/com.apple.Safari/WebKit")
        let (run, result) = try await scan(root: root)
        XCTAssertEqual(result.session.state, .completed)
        run.tree.read { reader in
            for index in 0..<reader.count {
                XCTAssertTrue(PathUtilities.isPath(reader.path(of: NodeID(index)), inside: root.path))
            }
        }
        let rootNode = try XCTUnwrap(run.tree.node(.root))
        XCTAssertEqual(classifier.catalog.rule(at: rootNode.compactClassification.ruleIndex)?.id, "cache.safari", "Ancestors are classified before scanning a sub-folder")
        XCTAssertEqual(rootNode.allocatedByteSize, result.session.summary.allocatedBytes)
    }

    func testExclusionsAndAppContainerGate() async throws {
        try fixture.file("home/Library/Containers/com.other.App/Data/big.bin", size: 2_000_000)
        let excluded = sample.home.appendingPathComponent("Projects").path
        let (run, result) = try await scan { scope in
            scope.exclusions = [excluded]
        }
        let projects = try XCTUnwrap(node(run, "Projects"))
        XCTAssertEqual(projects.scanState, .skipped)
        XCTAssertTrue(projects.flags.contains(.excluded))
        XCTAssertEqual(projects.allocatedByteSize, 0)
        XCTAssertEqual(node(run, "Library/Containers/com.other.App")?.scanState, .skipped)
        XCTAssertEqual(result.session.summary.issueCounts["appContainersSkipped"], 1)
        XCTAssertEqual(result.session.summary.issueCounts["excluded"], 1)

        let (included, _) = try await scan { scope in
            scope.includesAppContainers = true
        }
        XCTAssertEqual(node(included, "Library/Containers/com.other.App")?.scanState, .complete)
        XCTAssertGreaterThan(node(included, "Library/Containers/com.other.App")?.allocatedByteSize ?? 0, 1_000_000)
    }

    func testResultsStreamIncrementallyAndCanBeCancelled() async throws {
        for index in 0..<40 {
            try fixture.file("home/Bulk/folder-\(index)/file.bin", size: 300_000)
        }
        let repository = InMemoryScanSessionRepository()
        let coordinator = ScanCoordinator(
            repository: repository, classifier: classifier, enumerator: SlowEnumerator(delay: 0.02), persistInterval: .milliseconds(10),
            maximumConcurrency: 2
        )
        let run = try await coordinator.prepare(scope: ScanScope(kind: .home, rootURL: sample.home))
        let task = Task { await run.execute() }

        var observedPartial = false
        var generations = Set<UInt64>()
        for _ in 0..<200 {
            try await Task.sleep(for: .milliseconds(10))
            let progress = run.progress()
            generations.insert(run.tree.generation)
            if progress.filesDiscovered > 0 && !run.tree.isComplete {
                observedPartial = true
                if generations.count > 3 { break }
            }
        }
        XCTAssertTrue(observedPartial, "Partial results must be visible before the scan finishes")
        XCTAssertGreaterThan(generations.count, 1)

        let persistedDuringScan = try await repository.loadNodes(sessionID: run.initialSession.id)
        XCTAssertFalse(persistedDuringScan.isEmpty, "Results are persisted incrementally")

        let cancelledAt = Date()
        run.cancel()
        let result = await task.value
        XCTAssertLessThan(Date().timeIntervalSince(cancelledAt), 2)
        XCTAssertEqual(result.session.state, .cancelled)
        XCTAssertEqual(run.tree.pendingDirectoryCount, 0)
        run.tree.read { reader in
            for index in 0..<reader.count {
                XCTAssertTrue(reader.state(of: NodeID(index)).isFinal)
            }
        }
        XCTAssertEqual(run.tree.rootState, .partial)

        // The persisted snapshot restores as a consistent partial tree.
        let restored = try await coordinator.restore(sessionID: run.initialSession.id)
        XCTAssertEqual(restored?.session.state, .cancelled)
        XCTAssertEqual(restored?.tree.node(.root)?.allocatedByteSize, run.tree.node(.root)?.allocatedByteSize)
    }

    func testInterruptedSessionsAreRecovered() async throws {
        let repository = InMemoryScanSessionRepository()
        let coordinator = ScanCoordinator(repository: repository, classifier: classifier)
        let run = try await coordinator.prepare(scope: ScanScope(kind: .home, rootURL: sample.home))
        try await repository.upsertNodes(run.tree.drainChangedNodes(), sessionID: run.initialSession.id)
        // Simulate a crash: the run never executes and the session stays in progress.
        let recovered = try await repository.recoverInterruptedSessions()
        XCTAssertEqual(recovered, 1)
        let restored = try await coordinator.restore(sessionID: run.initialSession.id)
        XCTAssertEqual(restored?.session.state, .interrupted)
        XCTAssertEqual(restored?.tree.rootState, .partial)
    }

    func testRescanOfOneFolderUpdatesTotals() async throws {
        let repository = InMemoryScanSessionRepository()
        let coordinator = ScanCoordinator(repository: repository, classifier: classifier, persistInterval: .milliseconds(20))
        let run = try await coordinator.prepare(scope: ScanScope(kind: .home, rootURL: sample.home))
        let first = await run.execute()
        let before = try XCTUnwrap(run.tree.node(.root)?.allocatedByteSize)

        try fixture.file("home/Downloads/new-download.zip", size: 3_000_000)
        let downloads = try XCTUnwrap(run.tree.nodeID(forPath: sample.home.appendingPathComponent("Downloads").path))
        let rescan = try coordinator.prepareRescan(of: downloads, in: run.tree, session: first.session, existingIssues: first.issues)
        let second = await rescan.execute()
        XCTAssertEqual(second.session.state, .completed)
        XCTAssertTrue(run.tree.isComplete)
        let after = try XCTUnwrap(run.tree.node(.root)?.allocatedByteSize)
        XCTAssertGreaterThanOrEqual(after - before, 3_000_000)
        XCTAssertNotNil(run.tree.search("new-download.zip").first)
        XCTAssertEqual(second.session.id, first.session.id)
    }

    func testPreparationRejectsInvalidRoots() async throws {
        let coordinator = ScanCoordinator(repository: InMemoryScanSessionRepository(), classifier: classifier)
        do {
            _ = try await coordinator.prepare(scope: ScanScope(kind: .custom, rootURL: sample.home.appendingPathComponent(SampleHome.Path.linkOutside)))
            XCTFail("A symbolic link root must be rejected")
        } catch {
            XCTAssertEqual(error as? ScanPreparationError, .rootIsSymbolicLink(sample.home.appendingPathComponent(SampleHome.Path.linkOutside).path))
        }
        do {
            _ = try await coordinator.prepare(scope: ScanScope(kind: .custom, rootURL: sample.home.appendingPathComponent("does-not-exist")))
            XCTFail("Missing roots must be rejected")
        } catch {
            XCTAssertNotNil(error as? ScanPreparationError)
        }
    }

    func testReclassifierRestoresRuleBasedClassification() async throws {
        let (run, _) = try await scan()
        var rows = run.tree.allPersistedNodes()
        for index in rows.indices {
            rows[index].classification = .unclassified
        }
        let damaged = try ScanTree(rootURL: run.tree.rootURL, restoring: rows)
        TreeReclassifier.reclassify(damaged, classifier: classifier)
        for relative in [SampleHome.Path.safariCache, SampleHome.Path.nodeModules, SampleHome.Path.virtualEnvironment, SampleHome.Path.derivedDataProject] {
            let path = sample.home.appendingPathComponent(relative).path
            let original = run.tree.nodeID(forPath: path).flatMap { run.tree.node($0)?.compactClassification }
            let reclassified = damaged.nodeID(forPath: path).flatMap { damaged.node($0)?.compactClassification }
            XCTAssertEqual(original?.ruleIndex, reclassified?.ruleIndex, relative)
            XCTAssertEqual(original?.safety, reclassified?.safety, relative)
        }
        // Small-file groups keep their category unless they inherit one, so compare which categories exist.
        XCTAssertTrue(Set(run.tree.categoryAggregates().map(\.category)).isSubset(of: Set(damaged.categoryAggregates().map(\.category))))
    }
}
