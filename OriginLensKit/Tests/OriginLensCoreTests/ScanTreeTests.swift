@testable import OriginLensCore
import XCTest

final class ScanTreeTests: XCTestCase {
    func classification(_ category: FileCategory, _ safety: SafetyLevel = .lowRisk) -> CompactClassification {
        CompactClassification(ruleIndex: 1, category: category, safety: safety, confidencePercent: 90, traits: [.directMatch])
    }

    func file(_ name: String, size: Int64, category: FileCategory = .caches, modified: Double = 100) -> NodeInsertion {
        NodeInsertion(
            name: name, flags: [], state: .complete, logicalSize: size, allocatedSize: size, modified: modified, accessed: 0,
            created: 0, fileIdentifier: UInt64(abs(name.hashValue)), classification: classification(category)
        )
    }

    func directory(_ name: String) -> NodeInsertion {
        NodeInsertion(
            name: name, flags: [.directory], state: .pending, logicalSize: 0, allocatedSize: 0, modified: 50, accessed: 0,
            created: 0, fileIdentifier: 1, classification: .unclassified
        )
    }

    func makeTree() -> (ScanTree, NodeID, NodeID) {
        let tree = ScanTree(rootURL: URL(fileURLWithPath: "/tmp/root"))
        let ids = tree.apply(DirectoryListing(directory: .root, entries: [directory("a"), file("big.bin", size: 1_000), directory("b")]))
        let a = ids[0]
        let b = ids[2]
        tree.apply(DirectoryListing(
            directory: a,
            entries: [file("x.log", size: 300, category: .logs, modified: 900)],
            smallItems: [SmallItemsSummary(count: 5, logicalSize: 50, allocatedSize: 60, newestModified: 700, classification: classification(.caches))]
        ))
        return (tree, a, b)
    }

    func testSizesCountsAndDatesPropagateToAncestors() {
        let (tree, a, b) = makeTree()
        XCTAssertFalse(tree.isComplete, "b is still pending")
        let root = tree.node(.root)!
        XCTAssertEqual(root.byteSize, 1_350)
        XCTAssertEqual(root.allocatedByteSize, 1_360)
        XCTAssertEqual(root.fileCount, 7)
        XCTAssertEqual(tree.node(a)?.newestModifiedAt, Date(storedInterval: 900))
        XCTAssertEqual(tree.node(a)?.childCount, 6)
        XCTAssertEqual(tree.node(a)?.scanState, .complete)
        XCTAssertEqual(tree.node(b)?.scanState, .pending)
        XCTAssertEqual(tree.pendingDirectoryCount, 2, "root (still scanning) and b (pending)")

        tree.apply(DirectoryListing(directory: b, entries: []))
        XCTAssertTrue(tree.isComplete)
        XCTAssertEqual(tree.rootState, .complete)
        XCTAssertEqual(tree.pendingDirectoryCount, 0)
    }

    func testCategoryAggregatesIncludeSmallItemGroups() {
        let (tree, _, _) = makeTree()
        let aggregates = Dictionary(uniqueKeysWithValues: tree.categoryAggregates().map { ($0.category, $0) })
        XCTAssertEqual(aggregates[.caches]?.allocatedBytes, 1_060)
        XCTAssertEqual(aggregates[.caches]?.itemCount, 6)
        XCTAssertEqual(aggregates[.logs]?.allocatedBytes, 300)
    }

    func testUnlistableDirectoryCompletesParent() {
        let (tree, _, b) = makeTree()
        tree.markUnlistable(b, state: .inaccessible)
        XCTAssertEqual(tree.node(b)?.scanState, .inaccessible)
        XCTAssertEqual(tree.rootState, .complete)
    }

    func testFinalizeIncompleteMarksPendingWorkAsPartial() {
        let (tree, _, b) = makeTree()
        tree.finalizeIncomplete()
        XCTAssertEqual(tree.node(b)?.scanState, .partial)
        XCTAssertEqual(tree.rootState, .partial)
        XCTAssertEqual(tree.pendingDirectoryCount, 0)
    }

    func testRemovingANodeSubtractsItsSizeAndCategory() {
        let (tree, a, _) = makeTree()
        tree.markRemoved(a)
        let root = tree.node(.root)!
        XCTAssertEqual(root.byteSize, 1_000)
        XCTAssertEqual(root.fileCount, 1)
        XCTAssertTrue(tree.node(a)?.flags.contains(.removed) ?? false)
        XCTAssertFalse(tree.children(of: .root).contains { $0.id == a })
        let aggregates = Dictionary(uniqueKeysWithValues: tree.categoryAggregates().map { ($0.category, $0) })
        XCTAssertEqual(aggregates[.caches]?.allocatedBytes, 1_000)
        XCTAssertNil(aggregates[.logs])
    }

    func testResetForRescanClearsChildrenAndReopensAncestors() {
        let (tree, a, b) = makeTree()
        tree.apply(DirectoryListing(directory: b, entries: []))
        XCTAssertTrue(tree.isComplete)
        XCTAssertTrue(tree.resetForRescan(a))
        XCTAssertEqual(tree.node(.root)?.byteSize, 1_000)
        XCTAssertEqual(tree.node(a)?.scanState, .pending)
        XCTAssertFalse(tree.isComplete)
        tree.apply(DirectoryListing(directory: a, entries: [file("new.bin", size: 42)]))
        XCTAssertTrue(tree.isComplete)
        XCTAssertEqual(tree.node(.root)?.byteSize, 1_042)
    }

    func testPersistedSnapshotRoundTrip() throws {
        let (tree, a, _) = makeTree()
        tree.markRemoved(tree.children(of: a).first { $0.name == "x.log" }!.id)
        let rows = tree.allPersistedNodes()
        let restored = try ScanTree(rootURL: tree.rootURL, restoring: rows)
        XCTAssertEqual(restored.node(.root)?.byteSize, tree.node(.root)?.byteSize)
        XCTAssertEqual(restored.node(.root)?.fileCount, tree.node(.root)?.fileCount)
        XCTAssertEqual(restored.children(of: a).count, tree.children(of: a).count)
        XCTAssertEqual(restored.categoryAggregates(), tree.categoryAggregates())
        XCTAssertEqual(restored.node(tree.children(of: .root).first { $0.name == "b" }!.id)?.scanState, .partial, "Pending work restores as partial")
    }

    func testSnapshotValidationRejectsCorruptRows() {
        XCTAssertThrowsError(try ScanTree(rootURL: URL(fileURLWithPath: "/x"), restoring: []))
        let (tree, _, _) = makeTree()
        var rows = tree.allPersistedNodes()
        rows.swapAt(1, 2)
        XCTAssertThrowsError(try ScanTree(rootURL: tree.rootURL, restoring: rows))
    }

    func testDrainChangedNodesReturnsEachChangeOnce() {
        let (tree, _, b) = makeTree()
        XCTAssertEqual(tree.drainChangedNodes().count, tree.nodeCount)
        XCTAssertTrue(tree.drainChangedNodes().isEmpty)
        tree.apply(DirectoryListing(directory: b, entries: [file("late.bin", size: 5)]))
        let changed = Set(tree.drainChangedNodes().map(\.id))
        XCTAssertTrue(changed.contains(b.rawValue))
        XCTAssertTrue(changed.contains(0))
    }

    func testLookupSearchAndPaths() {
        let (tree, a, _) = makeTree()
        XCTAssertEqual(tree.nodeID(forPath: "/tmp/root/a"), a)
        XCTAssertEqual(tree.nodeID(forPath: "/tmp/root/A/X.LOG").flatMap { tree.path(of: $0) }, "/tmp/root/a/x.log")
        XCTAssertNil(tree.nodeID(forPath: "/tmp/other"))
        XCTAssertEqual(tree.search("LOG").map(\.name), ["x.log"])
        XCTAssertEqual(tree.ancestors(of: tree.nodeID(forPath: "/tmp/root/a/x.log")!).map(\.name), ["root", "a", "x.log"])
        let small = tree.children(of: a).first { $0.isSmallItemsGroup }
        XCTAssertEqual(small?.name, "5 smaller items")
        XCTAssertFalse(small?.canBeReviewedForCleanup ?? true)
    }

    func testConcurrentAppliesAreConsistent() {
        let tree = ScanTree(rootURL: URL(fileURLWithPath: "/tmp/root"))
        let directories = tree.apply(DirectoryListing(directory: .root, entries: (0..<64).map { directory("d\($0)") }))
        DispatchQueue.concurrentPerform(iterations: directories.count) { index in
            tree.apply(DirectoryListing(directory: directories[index], entries: (0..<50).map { file("f\($0)", size: 10) }))
        }
        XCTAssertTrue(tree.isComplete)
        XCTAssertEqual(tree.node(.root)?.fileCount, 64 * 50)
        XCTAssertEqual(tree.node(.root)?.byteSize, 64 * 50 * 10)
    }
}
