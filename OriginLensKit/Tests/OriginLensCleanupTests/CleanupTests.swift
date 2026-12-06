@testable import OriginLensCleanup
import OriginLensClassification
import OriginLensCore
import OriginLensTestSupport
import XCTest

final class CleanupPlannerTests: XCTestCase {
    var fixture: FixtureBuilder!
    var home: URL!
    var planner: CleanupPlanner!

    override func setUpWithError() throws {
        fixture = try FixtureBuilder(name: "Planner")
        home = try fixture.directory("home")
        let policy = ProtectedPathPolicy(homeDirectory: home, systemRoots: ["/System", "/usr", "/bin", "/sbin"])
        planner = CleanupPlanner(policy: policy)
    }

    override func tearDown() {
        fixture.remove()
    }

    func request(
        _ relative: String,
        safety: SafetyLevel = .lowRisk,
        kind: NodeKind = .directory,
        bytes: Int64 = 1_000,
        active: Bool = false,
        identity: UInt64? = nil,
        duplicateGroup: String? = nil,
        copies: Int? = nil,
        modifiedDaysAgo: Double = 10
    ) -> CleanupRequestItem {
        let url = home.appendingPathComponent(relative)
        let fileIdentifier = identity ?? (lstatInode(url.path) ?? 0)
        let classification = ClassificationResult(
            category: .caches, safetyLevel: safety, confidence: 0.9, riskScore: safety.baseRisk, explanation: "Because.",
            evidence: [], recommendedAction: .moveToTrash, ruleIdentifier: "test.rule"
        )
        let candidate = CleanupCandidate(
            nodeID: nil, url: url, name: url.lastPathComponent, kind: kind, allocatedBytes: bytes, logicalBytes: bytes,
            classification: classification, group: .safeCleanup, modifiedAt: FixtureBuilder.daysAgo(modifiedDaysAgo), accessedAt: nil,
            appearsActivelyUsed: active, duplicateGroupID: duplicateGroup
        )
        return CleanupRequestItem(candidate: candidate, expectedFileIdentifier: fileIdentifier, scanRootPath: home.path, duplicateGroupID: duplicateGroup, duplicateCopyCount: copies)
    }

    func lstatInode(_ path: String) -> UInt64? {
        LiveCleanupFileSystem().facts(atPath: path).fileIdentifier
    }

    func reason(_ plan: CleanupPlan, _ relative: String) -> CleanupSkipReason? {
        plan.skipped.first { $0.request.path.hasSuffix("/" + relative) }?.reason
    }

    func testPlansValidItemsAndSummarizesRisk() throws {
        try fixture.file("home/Library/Caches/com.example/a.bin", size: 10)
        try fixture.file("home/Downloads/setup.dmg", size: 10)
        let plan = planner.plan([
            request("Library/Caches/com.example", bytes: 5_000, active: true),
            request("Downloads/setup.dmg", safety: .reviewRequired, kind: .file, bytes: 2_000),
        ])
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertTrue(plan.skipped.isEmpty)
        XCTAssertEqual(plan.totalBytes, 7_000)
        XCTAssertEqual(plan.countsBySafety[.lowRisk], 1)
        XCTAssertEqual(plan.countsBySafety[.reviewRequired], 1)
        XCTAssertEqual(plan.activeItemCount, 1)
        XCTAssertFalse(plan.items.first { $0.candidate.name == "com.example" }?.warnings.isEmpty ?? true)
    }

    func testProtectedAndHighRiskItemsAreSkipped() throws {
        try fixture.file("home/.ssh/id_ed25519", size: 10)
        try fixture.file("home/Library/Preferences/com.example.plist", size: 10)
        try fixture.file("home/Documents/report.docx", size: 10)
        try fixture.directory("home/Library/Caches")
        let plan = planner.plan([
            request(".ssh/id_ed25519", kind: .file),
            request("Library/Preferences/com.example.plist", kind: .file),
            request("Documents/report.docx", safety: .highRisk, kind: .file),
            request("Library/Caches"),
            request("Weird", safety: .protected),
        ])
        XCTAssertTrue(plan.items.isEmpty)
        if case .protectedLocation(let detail)? = reason(plan, ".ssh/id_ed25519") {
            XCTAssertTrue(detail.contains("credentials"))
        } else {
            XCTFail("Credentials must be protected")
        }
        XCTAssertEqual(reason(plan, "Library/Preferences/com.example.plist"), .highRiskNotConfirmed)
        XCTAssertEqual(reason(plan, "Documents/report.docx"), .highRiskNotConfirmed)
        if case .protectedLocation? = reason(plan, "Library/Caches") {} else { XCTFail("Structural folders are protected") }
        XCTAssertEqual(reason(plan, "Weird"), .protectedClassification)

        let confirmed = planner.plan([request("Documents/report.docx", safety: .highRisk, kind: .file)], confirmedHighRiskIDs: [home.appendingPathComponent("Documents/report.docx").path])
        XCTAssertEqual(confirmed.items.count, 1, "High-risk items can be moved only after individual confirmation")
    }

    func testFileSystemChangesAreDetected() throws {
        try fixture.file("home/gone.bin", size: 10)
        let missing = request("gone.bin", kind: .file)
        try FileManager.default.removeItem(at: home.appendingPathComponent("gone.bin"))

        try fixture.file("home/replaced.bin", size: 10)
        let replaced = request("replaced.bin", kind: .file)
        try FileManager.default.removeItem(at: home.appendingPathComponent("replaced.bin"))
        try fixture.file("home/filler.bin", size: 10)
        try fixture.file("home/replaced.bin", size: 20)

        try fixture.file("home/folder/inside.bin", size: 10)
        let throughLink = request("folder/inside.bin", kind: .file)
        try FileManager.default.moveItem(at: home.appendingPathComponent("folder"), to: fixture.url("elsewhere"))
        try fixture.symbolicLink("home/folder", destination: fixture.path("elsewhere"))

        try fixture.file("home/locked.bin", size: 10)
        XCTAssertEqual(chflags(home.appendingPathComponent("locked.bin").path, UInt32(UF_IMMUTABLE)), 0)
        defer { chflags(home.appendingPathComponent("locked.bin").path, 0) }

        let plan = planner.plan([missing, replaced, throughLink, request("locked.bin", kind: .file)])
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(reason(plan, "gone.bin"), .notFound)
        XCTAssertEqual(reason(plan, "replaced.bin"), .changedSinceScan)
        XCTAssertEqual(reason(plan, "folder/inside.bin"), .symbolicLinkInPath)
        XCTAssertEqual(reason(plan, "locked.bin"), .locked)
    }

    func testUnreadableItemsAreSkippedWithAnExplanation() throws {
        try fixture.file("home/locked-folder/item.bin", size: 10)
        let locked = request("locked-folder/item.bin", kind: .file)
        try fixture.makeUnreadable("home/locked-folder")
        let plan = planner.plan([locked])
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(reason(plan, "locked-folder/item.bin"), .notAccessible)
        XCTAssertEqual(LiveCleanupFileSystem().facts(atPath: fixture.path("home/locked-folder/item.bin")), .inaccessible)
        XCTAssertEqual(LiveCleanupFileSystem().facts(atPath: fixture.path("home/never-existed")), .missing)
    }

    func testScopeNestingTrashAndDuplicateRules() throws {
        try fixture.file("home/Caches/app/nested/file.bin", size: 10)
        try fixture.file("home/.Trash/old.bin", size: 10)
        try fixture.file("outside/x.bin", size: 10)
        try fixture.file("home/dups/a.jpg", size: 10)
        try fixture.file("home/dups/b.jpg", size: 10)

        var outside = request("../outside/x.bin", kind: .file)
        outside = CleanupRequestItem(candidate: outside.candidate, expectedFileIdentifier: nil, scanRootPath: home.path)
        let plan = planner.plan([
            request("Caches/app"),
            request("Caches/app/nested"),
            request(".Trash/old.bin", kind: .file),
            outside,
            request("", kind: .directory),
            request("dups/a.jpg", kind: .file, duplicateGroup: "hash", copies: 2, modifiedDaysAgo: 100),
            request("dups/b.jpg", kind: .file, duplicateGroup: "hash", copies: 2, modifiedDaysAgo: 1),
            request("Other/small", kind: .smallItems),
        ])
        XCTAssertEqual(plan.items.map(\.candidate.name).sorted(), ["app", "b.jpg"])
        XCTAssertEqual(reason(plan, "Caches/app/nested"), .coveredBySelectedFolder("app"))
        XCTAssertEqual(reason(plan, ".Trash/old.bin"), .alreadyInTrash)
        XCTAssertEqual(reason(plan, "outside/x.bin"), .outsideScanScope)
        XCTAssertTrue(plan.skipped.contains { $0.reason == .scanRoot })
        XCTAssertEqual(reason(plan, "dups/a.jpg"), .lastCopyOfDuplicate, "The oldest copy is kept when every copy is selected")
        XCTAssertTrue(plan.skipped.contains { $0.reason == .notAnItem })
        for skipped in plan.skipped {
            XCTAssertFalse(skipped.reason.explanation.isEmpty)
        }
    }

    /// The copies of a group found by a duplicate analysis, as the analysis reports them.
    private func duplicateGroup(_ relativePaths: [String], hash: String = "hash") -> DuplicateGroup {
        let copies = relativePaths.enumerated().map { index, relative in
            let url = home.appendingPathComponent(relative)
            return DuplicateCopy(
                url: url, nodeID: nil, logicalBytes: 10, allocatedBytes: 10, modifiedAt: nil, createdAt: nil,
                fileIdentifier: lstatInode(url.path) ?? UInt64(index), contentIdentifier: nil, isInSensitiveLocation: false
            )
        }
        return DuplicateGroup(contentHash: hash, fileSize: 10, copies: copies)
    }

    func testACopyAddedOutsideTheDuplicatesListIsStillACopy() throws {
        try fixture.file("home/dups/original.bin", size: 10)
        try fixture.file("home/dups/copy.bin", size: 10)
        // copy.bin comes from the duplicates list; original.bin from the Explorer, which knows nothing of duplicates.
        let requests = [
            request("dups/original.bin", kind: .file, modifiedDaysAgo: 100),
            request("dups/copy.bin", kind: .file, duplicateGroup: "hash", copies: 2, modifiedDaysAgo: 1),
        ]
        XCTAssertEqual(planner.plan(requests).items.count, 2, "Without the analysis' groups nothing links the two")
        let plan = planner.plan(requests, duplicateGroups: [duplicateGroup(["dups/original.bin", "dups/copy.bin"])])
        XCTAssertEqual(plan.items.map(\.candidate.name), ["copy.bin"])
        XCTAssertEqual(reason(plan, "dups/original.bin"), .lastCopyOfDuplicate, "The oldest copy is kept")
    }

    func testACopyInsideASelectedFolderCountsAsSelected() throws {
        try fixture.file("home/Exports/photo.jpg", size: 10)
        try fixture.file("home/Albums/photo.jpg", size: 10)
        let requests = [request("Exports"), request("Albums/photo.jpg", kind: .file)]
        let plan = planner.plan(requests, duplicateGroups: [duplicateGroup(["Exports/photo.jpg", "Albums/photo.jpg"])])
        XCTAssertEqual(plan.items.map(\.candidate.name), ["Exports"])
        XCTAssertEqual(reason(plan, "Albums/photo.jpg"), .lastCopyOfDuplicate, "The folder takes one copy; the other stays")

        let elsewhere = planner.plan(requests, duplicateGroups: [duplicateGroup(["Albums/photo.jpg", "Archive/photo.jpg"])])
        XCTAssertEqual(elsewhere.items.count, 2, "With a copy elsewhere that is not selected, both can go")
    }
}

/// Journal repository that fails on demand.
actor FailingJournal: CleanupJournalRepository {
    let base = InMemoryCleanupJournalRepository()
    var failCreate = false
    var failUpserts = false

    init(failCreate: Bool = false, failUpserts: Bool = false) {
        self.failCreate = failCreate
        self.failUpserts = failUpserts
    }

    struct Failure: Error {}

    func createOperation(_ operation: CleanupOperation) async throws {
        if failCreate { throw Failure() }
        try await base.createOperation(operation)
    }

    func updateOperation(_ operation: CleanupOperation) async throws { try await base.updateOperation(operation) }

    func upsertEntry(_ entry: CleanupJournalEntry) async throws {
        if failUpserts { throw Failure() }
        try await base.upsertEntry(entry)
    }

    func operations(limit: Int) async throws -> [CleanupOperation] { try await base.operations(limit: limit) }
    func entries(operationID: UUID) async throws -> [CleanupJournalEntry] { try await base.entries(operationID: operationID) }
    func entries(status: CleanupEntryStatus) async throws -> [CleanupJournalEntry] { try await base.entries(status: status) }
}

final class CleanupCoordinatorTests: XCTestCase {
    var fixture: FixtureBuilder!
    var home: URL!
    var planner: CleanupPlanner!
    var trash: SimulatedTrashService!

    override func setUpWithError() throws {
        fixture = try FixtureBuilder(name: "Cleanup")
        home = try fixture.directory("home")
        planner = CleanupPlanner(policy: ProtectedPathPolicy(homeDirectory: home, systemRoots: ["/System"]))
        trash = SimulatedTrashService(trashFolder: fixture.url("FakeTrash"))
    }

    override func tearDown() {
        fixture.remove()
    }

    func plan(_ relatives: [String]) throws -> CleanupPlan {
        let requests = relatives.map { relative -> CleanupRequestItem in
            let url = home.appendingPathComponent(relative)
            let classification = ClassificationResult(
                category: .caches, safetyLevel: .lowRisk, confidence: 0.9, riskScore: 0.2, explanation: "Regenerable cache.",
                evidence: [], recommendedAction: .moveToTrash, ruleIdentifier: "cache.user"
            )
            let candidate = CleanupCandidate(
                nodeID: nil, url: url, name: url.lastPathComponent, kind: .directory, allocatedBytes: 1_000, logicalBytes: 1_000,
                classification: classification, group: .safeCleanup, modifiedAt: nil, accessedAt: nil, appearsActivelyUsed: false
            )
            return CleanupRequestItem(candidate: candidate, expectedFileIdentifier: LiveCleanupFileSystem().facts(atPath: url.path).fileIdentifier, scanRootPath: home.path)
        }
        return planner.plan(requests)
    }

    func testDryRunMovesNothingButRecordsWhatWouldHappen() async throws {
        try fixture.file("home/Caches/a/data.bin", size: 100)
        let journal = InMemoryCleanupJournalRepository()
        let coordinator = CleanupCoordinator(planner: planner, trash: trash, journal: journal)
        let report = await coordinator.execute(try plan(["Caches/a"]), dryRun: true)
        XCTAssertEqual(report.operation.state, .dryRun)
        XCTAssertEqual(report.simulated.count, 1)
        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("Caches/a/data.bin").path))
        let awaited1 = try await journal.entries(operationID: report.operation.id).first?.status
        XCTAssertEqual(awaited1, .simulated)
    }

    func testMovesToTrashJournalsAndRestores() async throws {
        try fixture.file("home/Caches/a/data.bin", size: 100)
        try fixture.file("home/Caches/b/data.bin", size: 100)
        let journal = InMemoryCleanupJournalRepository()
        let coordinator = CleanupCoordinator(planner: planner, trash: trash, journal: journal)
        let progress = ProgressRecorder()
        let report = await coordinator.execute(try plan(["Caches/a", "Caches/b"]), dryRun: false) { done, total in
            progress.record(done, total)
        }
        XCTAssertEqual(report.operation.state, .completed)
        XCTAssertEqual(report.moved.count, 2)
        XCTAssertEqual(report.movedBytes, 2_000)
        XCTAssertEqual(progress.last?.0, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("Caches/a").path))
        let entry = try XCTUnwrap(report.moved.first { $0.originalPath.hasSuffix("Caches/a") })
        let trashPath = try XCTUnwrap(entry.trashPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashPath))
        XCTAssertTrue(entry.canBeRestored)
        let awaited2 = try await journal.entries(status: .movedToTrash).count
        XCTAssertEqual(awaited2, 2)
        let awaited3 = try await journal.operations(limit: 1).first?.movedBytes
        XCTAssertEqual(awaited3, 2_000)

        let restored = await coordinator.restore(entry)
        guard case .success(let restoredEntry) = restored else { return XCTFail("Restore failed: \(restored)") }
        XCTAssertEqual(restoredEntry.status, .restored)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("Caches/a/data.bin").path))

        // Restoring twice fails safely.
        let again = await coordinator.restore(entry)
        if case .failure(let error) = again {
            XCTAssertEqual(error, .itemMissingFromTrash)
        } else {
            XCTFail("Second restore must fail")
        }
    }

    func testRestoreNeverOverwritesExistingItems() async throws {
        try fixture.file("home/Caches/a/data.bin", size: 100)
        let coordinator = CleanupCoordinator(planner: planner, trash: trash, journal: InMemoryCleanupJournalRepository())
        let report = await coordinator.execute(try plan(["Caches/a"]), dryRun: false)
        try fixture.file("home/Caches/a/new.bin", size: 1)
        let result = await coordinator.restore(try XCTUnwrap(report.moved.first))
        if case .failure(let error) = result {
            XCTAssertEqual(error, .destinationExists)
        } else {
            XCTFail("Restore must not overwrite")
        }
    }

    func testFailuresAndLastMomentChangesAreReported() async throws {
        try fixture.file("home/Caches/fails/data.bin", size: 100)
        try fixture.file("home/Caches/vanishes/data.bin", size: 100)
        try fixture.file("home/Caches/works/data.bin", size: 100)
        trash.setFailure(.permissionDenied, forName: "fails")
        let coordinator = CleanupCoordinator(planner: planner, trash: trash, journal: InMemoryCleanupJournalRepository())
        let plan = try plan(["Caches/fails", "Caches/vanishes", "Caches/works"])
        XCTAssertEqual(plan.items.count, 3)
        try FileManager.default.moveItem(at: home.appendingPathComponent("Caches/vanishes"), to: fixture.url("moved-away"))

        let report = await coordinator.execute(plan, dryRun: false)
        XCTAssertEqual(report.operation.state, .completedWithIssues)
        XCTAssertEqual(report.moved.map(\.name), ["works"])
        XCTAssertEqual(report.failed.map(\.name), ["fails"])
        XCTAssertEqual(report.failed.first?.message, TrashServiceError.permissionDenied.localizedDescription)
        XCTAssertEqual(report.skipped.map(\.name), ["vanishes"])
        XCTAssertEqual(report.skipped.first?.message, CleanupSkipReason.notFound.explanation)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("Caches/fails").path))
    }

    func testNothingIsMovedWithoutAJournal() async throws {
        try fixture.file("home/Caches/a/data.bin", size: 100)
        let coordinator = CleanupCoordinator(planner: planner, trash: trash, journal: FailingJournal(failCreate: true))
        let report = await coordinator.execute(try plan(["Caches/a"]), dryRun: false)
        XCTAssertNotNil(report.journalError)
        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("Caches/a").path))

        let noEntries = CleanupCoordinator(planner: planner, trash: trash, journal: FailingJournal(failUpserts: true))
        let second = await noEntries.execute(try plan(["Caches/a"]), dryRun: false)
        XCTAssertTrue(second.moved.isEmpty)
        XCTAssertEqual(second.skipped.count, 1)
    }

    func testJournalRecoveryAfterInterruption() async throws {
        try fixture.file("home/Caches/still-here/data.bin", size: 100)
        let journal = InMemoryCleanupJournalRepository()
        let operation = CleanupOperation(isDryRun: false, plannedBytes: 2_000, itemCount: 2)
        try await journal.createOperation(operation)
        let stillHere = CleanupJournalEntry(
            operationID: operation.id, originalPath: home.appendingPathComponent("Caches/still-here").path, allocatedBytes: 1_000,
            category: .caches, safetyLevel: .lowRisk, ruleIdentifier: "cache.user", explanation: "", status: .pending
        )
        let gone = CleanupJournalEntry(
            operationID: operation.id, originalPath: home.appendingPathComponent("Caches/gone").path, allocatedBytes: 1_000,
            category: .caches, safetyLevel: .lowRisk, ruleIdentifier: "cache.user", explanation: "", status: .pending
        )
        try await journal.upsertEntry(stillHere)
        try await journal.upsertEntry(gone)

        let coordinator = CleanupCoordinator(planner: planner, trash: trash, journal: journal)
        let report = await coordinator.recoverInterruptedOperations()
        XCTAssertEqual(report.interruptedOperations, 1)
        XCTAssertEqual(report.notMoved.map(\.id), [stillHere.id])
        XCTAssertEqual(report.needsVerification.map(\.id), [gone.id])
        let awaited4 = try await journal.entries(status: .pending).isEmpty
        XCTAssertTrue(awaited4)
        let awaited5 = try await journal.operations(limit: 1).first?.state
        XCTAssertEqual(awaited5, .interrupted)
        let second = await coordinator.recoverInterruptedOperations()
        XCTAssertTrue(second.isEmpty, "Recovery is idempotent")
    }

    func testTrashErrorsAreTranslatedToPlainLanguage() {
        XCTAssertEqual(TrashServiceError.from(CocoaError(.fileWriteNoPermission)), .permissionDenied)
        XCTAssertEqual(TrashServiceError.from(NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError)), .unsupportedVolume)
        XCTAssertEqual(TrashServiceError.from(POSIXError(.EBUSY)), .locked)
        for error in [TrashServiceError.destinationExists, .originalFolderMissing, .itemMissingFromTrash, .unsupportedVolume, .permissionDenied, .locked] {
            XCTAssertFalse(error.localizedDescription.isEmpty)
            XCTAssertFalse(error.localizedDescription.lowercased().contains("permanently deleted"))
        }
    }
}

final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(Int, Int)] = []

    func record(_ done: Int, _ total: Int) {
        lock.lock()
        values.append((done, total))
        lock.unlock()
    }

    var last: (Int, Int)? {
        lock.lock()
        defer { lock.unlock() }
        return values.last
    }
}
