import OriginLensClassification
import OriginLensCore
@testable import OriginLensPersistence
import OriginLensScanner
import OriginLensTestSupport
import XCTest

final class SQLiteStoreTests: XCTestCase {
    var fixture: FixtureBuilder!

    override func setUpWithError() throws {
        fixture = try FixtureBuilder(name: "SQLite")
    }

    override func tearDown() {
        fixture.remove()
    }

    func session(startedAt: Date = Date(), state: ScanSessionState = .inProgress) -> ScanSession {
        ScanSession(
            scope: ScanScope(kind: .home, rootURL: URL(fileURLWithPath: "/Users/tester"), exclusions: ["/Users/tester/VMs"]),
            startedAt: startedAt, state: state, summary: ScanSummary(allocatedBytes: 42, fileCount: 3, categories: [CategoryAggregate(category: .caches, allocatedBytes: 42, logicalBytes: 40, itemCount: 3)]),
            ruleCatalogVersion: RuleCatalog.version, volume: VolumeInfo(name: "Macintosh HD", mountPath: "/", totalCapacity: 1_000, availableCapacity: 500)
        )
    }

    func node(_ id: UInt32, parent: UInt32 = PersistedNode.noParent, name: String) -> PersistedNode {
        PersistedNode(
            id: id, parentID: parent, name: name, flags: [.directory, .hidden], state: .complete, logicalSize: 10, allocatedSize: 4_096,
            fileCount: 1, directoryCount: 0, childCount: 1, modified: 1.5, newestModified: 2.5, accessed: 3.5, created: 0.5,
            fileIdentifier: UInt64.max - UInt64(id),
            classification: CompactClassification(ruleIndex: 12, category: .buildOutputs, safety: .lowRisk, confidencePercent: 88, traits: [.directMatch, .subtreeRoot]),
            markers: [.packageJSON, .gitRepository]
        )
    }

    func testSessionsRoundTripAndRecoverFromInterruption() async throws {
        let store = try SQLiteStore(url: nil)
        let older = session(startedAt: Date(timeIntervalSinceNow: -100), state: .completed)
        var newer = session()
        try await store.createSession(older)
        try await store.createSession(newer)

        let loaded = try await store.session(id: newer.id)
        XCTAssertEqual(loaded, newer)
        let awaited1 = try await store.sessions(limit: 10).map(\.id)
        XCTAssertEqual(awaited1, [newer.id, older.id])

        newer.state = .completed
        newer.finishedAt = Date()
        try await store.updateSession(newer)
        let awaited2 = try await store.session(id: newer.id)?.state
        XCTAssertEqual(awaited2, .completed)

        let interrupted = session()
        try await store.createSession(interrupted)
        let awaited3 = try await store.recoverInterruptedSessions()
        XCTAssertEqual(awaited3, 1)
        let awaited4 = try await store.session(id: interrupted.id)?.state
        XCTAssertEqual(awaited4, .interrupted)
    }

    func testNodesIssuesAndPruning() async throws {
        let store = try SQLiteStore(url: nil)
        let first = session(startedAt: Date(timeIntervalSinceNow: -50))
        let second = session()
        try await store.createSession(first)
        try await store.createSession(second)

        let rows = [node(0, name: "root"), node(1, parent: 0, name: "Ünïcødé 名前")]
        try await store.upsertNodes(rows, sessionID: first.id)
        var updated = rows[1]
        updated.allocatedSize = 99
        try await store.upsertNodes([updated], sessionID: first.id)
        let loaded = try await store.loadNodes(sessionID: first.id)
        XCTAssertEqual(loaded, [rows[0], updated])

        let issues = [ScanIssue(kind: .privacyProtected, path: "/Users/tester/Library/Mail", detail: nil), ScanIssue(kind: .ioError, path: "/x", detail: "Input/output error")]
        try await store.saveIssues(issues, sessionID: first.id)
        let awaited5 = Set(try await store.loadIssues(sessionID: first.id))
        XCTAssertEqual(awaited5, Set(issues))

        try await store.upsertNodes([node(0, name: "root")], sessionID: second.id)
        try await store.pruneNodeData(keepingLatest: 1)
        let awaited6 = try await store.loadNodes(sessionID: first.id).isEmpty
        XCTAssertTrue(awaited6)
        let awaited7 = try await store.loadNodes(sessionID: second.id).count
        XCTAssertEqual(awaited7, 1)
        let awaited8 = try await store.session(id: first.id)
        XCTAssertNotNil(awaited8, "Summaries survive pruning")

        try await store.deleteSession(id: second.id)
        let awaited9 = try await store.session(id: second.id)
        XCTAssertNil(awaited9)
        let awaited10 = try await store.loadNodes(sessionID: second.id).isEmpty
        XCTAssertTrue(awaited10, "Deleting a session cascades")
    }

    func testCleanupJournalAndHashCache() async throws {
        let store = try SQLiteStore(url: nil)
        var operation = CleanupOperation(isDryRun: false, plannedBytes: 1_000, itemCount: 2)
        try await store.createOperation(operation)
        var entry = CleanupJournalEntry(
            operationID: operation.id, originalPath: "/Users/tester/Library/Caches/x", allocatedBytes: 1_000, category: .caches,
            safetyLevel: .lowRisk, ruleIdentifier: "cache.user", explanation: "Cache.", status: .pending
        )
        try await store.upsertEntry(entry)
        let awaited11 = try await store.entries(status: .pending).map(\.id)
        XCTAssertEqual(awaited11, [entry.id])
        entry.status = .movedToTrash
        entry.trashPath = "/Users/tester/.Trash/x"
        try await store.upsertEntry(entry)
        let awaited12 = try await store.entries(status: .pending).isEmpty
        XCTAssertTrue(awaited12)
        let awaited13 = try await store.entries(operationID: operation.id).first?.trashPath
        XCTAssertEqual(awaited13, "/Users/tester/.Trash/x")

        operation.state = .completed
        operation.movedBytes = 1_000
        try await store.updateOperation(operation)
        let awaited14 = try await store.operations(limit: 5).first?.state
        XCTAssertEqual(awaited14, .completed)
        let awaited15 = try await store.operations(limit: 5).first?.movedBytes
        XCTAssertEqual(awaited15, 1_000)

        let record = FileHashRecord(path: "/a", fileIdentifier: UInt64.max, size: 5, modified: 1.25, partialHash: "p", fullHash: nil)
        try await store.store([record])
        let cached = try await store.records(forPaths: ["/a", "/missing"])
        XCTAssertEqual(cached, ["/a": record])
        XCTAssertTrue(cached["/a"]!.matches(fileIdentifier: UInt64.max, size: 5, modified: 1.25))
    }

    func testDatabaseFilePersistsAcrossReopenAndCanBeErased() async throws {
        let url = fixture.url("db/OriginLens.sqlite")
        let original = session(state: .completed)
        do {
            let store = try SQLiteStore(url: url)
            try await store.createSession(original)
            try await store.upsertNodes([node(0, name: "root")], sessionID: original.id)
        }
        let reopened = try SQLiteStore(url: url)
        let awaited16 = try await reopened.session(id: original.id)
        XCTAssertEqual(awaited16, original)
        let awaited17 = try await reopened.loadNodes(sessionID: original.id).count
        XCTAssertEqual(awaited17, 1)
        try await reopened.eraseAllData()
        let awaited18 = try await reopened.sessions(limit: 10).isEmpty
        XCTAssertTrue(awaited18)
    }

    func testErasingSavedDataRemovesEveryRecordAndEmptiesTheLog() async throws {
        let url = fixture.url("erase/OriginLens.sqlite")
        let store = try SQLiteStore(url: url)
        let scan = session(state: .completed)
        try await store.createSession(scan)
        try await store.upsertNodes([node(0, name: "root")], sessionID: scan.id)
        let operation = CleanupOperation(isDryRun: false, plannedBytes: 10, itemCount: 1)
        try await store.createOperation(operation)
        try await store.upsertEntry(CleanupJournalEntry(
            operationID: operation.id, originalPath: "/Users/tester/Library/Caches/x", allocatedBytes: 10, category: .caches,
            safetyLevel: .lowRisk, ruleIdentifier: "cache.user", explanation: "Cache.", status: .movedToTrash
        ))
        try await store.store([FileHashRecord(path: "/a", fileIdentifier: 1, size: 5, modified: 1, partialHash: "p", fullHash: nil)])

        let eraser: any SavedDataEraser = store
        try await eraser.eraseSavedData()

        let sessions = try await store.sessions(limit: 10)
        XCTAssertTrue(sessions.isEmpty, "Scan results are gone")
        let operations = try await store.operations(limit: 10)
        XCTAssertTrue(operations.isEmpty, "The cleanup history is gone")
        let entries = try await store.entries(operationID: operation.id)
        XCTAssertTrue(entries.isEmpty, "The journal entries are gone")
        let hashes = try await store.records(forPaths: ["/a"])
        XCTAssertTrue(hashes.isEmpty, "Cached fingerprints are gone")
        let log = URL(fileURLWithPath: url.path + "-wal")
        let logSize = (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) ?? 0
        XCTAssertEqual(logSize, 0, "No copy of the erased records is left in the write-ahead log")
    }

    func testErasingInMemoryDataEmptiesEveryStore() async throws {
        let scans = InMemoryScanSessionRepository()
        let journal = InMemoryCleanupJournalRepository()
        let hashes = InMemoryFileHashCache()
        let scan = session(state: .completed)
        try await scans.createSession(scan)
        let operation = CleanupOperation(isDryRun: false, plannedBytes: 10, itemCount: 1)
        try await journal.createOperation(operation)
        try await hashes.store([FileHashRecord(path: "/a", fileIdentifier: 1, size: 5, modified: 1, partialHash: "p", fullHash: nil)])

        try await InMemorySavedDataEraser(scans: scans, journal: journal, hashes: hashes).eraseSavedData()

        let sessions = try await scans.sessions(limit: 10)
        XCTAssertTrue(sessions.isEmpty)
        let operations = try await journal.operations(limit: 10)
        XCTAssertTrue(operations.isEmpty)
        let records = try await hashes.records(forPaths: ["/a"])
        XCTAssertTrue(records.isEmpty)
    }

    func testScanIntegrationWithSQLiteRestoresTheSameTree() async throws {
        let sample = try SampleHome.build(in: fixture)
        let classifier = ClassificationEngine.forFixture(home: sample.home)
        let store = try SQLiteStore(url: fixture.url("scan.sqlite"))
        let coordinator = ScanCoordinator(repository: store, classifier: classifier, persistInterval: .milliseconds(5))
        let run = try await coordinator.prepare(scope: ScanScope(kind: .home, rootURL: sample.home))
        let result = await run.execute()
        XCTAssertNil(result.persistenceError)

        let restored = try await XCTUnwrapAsync(await coordinator.restore(sessionID: result.session.id))
        XCTAssertEqual(restored.session.summary.allocatedBytes, result.session.summary.allocatedBytes)
        XCTAssertEqual(restored.tree.nodeCount, run.tree.nodeCount)
        XCTAssertEqual(restored.tree.categoryAggregates(), run.tree.categoryAggregates())
        XCTAssertEqual(restored.issues.count, result.issues.count)
        let path = sample.home.appendingPathComponent(SampleHome.Path.nodeModules).path
        XCTAssertEqual(
            restored.tree.nodeID(forPath: path).flatMap { restored.tree.node($0)?.compactClassification },
            run.tree.nodeID(forPath: path).flatMap { run.tree.node($0)?.compactClassification }
        )
    }

    func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
        try XCTUnwrap(value, file: file, line: line)
    }
}

final class UserDefaultsRepositoryTests: XCTestCase {
    func testSettingsAndBookmarksPersistInTheirOwnSuite() throws {
        let suite = "OriginLensTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = UserDefaultsSettingsRepository(defaults: defaults)
        XCTAssertEqual(settings.load(), UserSettings())
        var changed = UserSettings()
        changed.hasCompletedOnboarding = true
        changed.exclusions = ["/Users/tester/VMs"]
        changed.intelligence.localModelEnabled = true
        settings.save(changed)
        XCTAssertEqual(UserDefaultsSettingsRepository(defaults: defaults).load(), changed)

        let bookmarks = UserDefaultsBookmarkStore(defaults: defaults)
        bookmarks.saveBookmarkData(Data([1, 2, 3]), forPath: "/Users/tester")
        XCTAssertEqual(bookmarks.bookmarkData(forPath: "/Users/tester"), Data([1, 2, 3]))
        XCTAssertEqual(bookmarks.bookmarkedPaths(), ["/Users/tester"])
        bookmarks.removeBookmark(forPath: "/Users/tester")
        XCTAssertTrue(bookmarks.bookmarkedPaths().isEmpty)
    }
}
