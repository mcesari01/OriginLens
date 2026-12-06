import Foundation

/// One entry discovered while listing a directory.
public struct NodeInsertion: Sendable {
    public var name: String
    public var flags: NodeFlags
    public var state: ScanState
    public var logicalSize: Int64
    public var allocatedSize: Int64
    public var modified: Double
    public var accessed: Double
    public var created: Double
    public var fileIdentifier: UInt64
    public var classification: CompactClassification

    public init(
        name: String,
        flags: NodeFlags,
        state: ScanState,
        logicalSize: Int64,
        allocatedSize: Int64,
        modified: Double,
        accessed: Double,
        created: Double,
        fileIdentifier: UInt64,
        classification: CompactClassification
    ) {
        self.name = name
        self.flags = flags
        self.state = state
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.modified = modified
        self.accessed = accessed
        self.created = created
        self.fileIdentifier = fileIdentifier
        self.classification = classification
    }

    public var isDirectory: Bool { flags.contains(.directory) }
}

/// Files below the retention threshold, grouped per directory.
public struct SmallItemsSummary: Sendable {
    public var count: Int
    public var logicalSize: Int64
    public var allocatedSize: Int64
    public var newestModified: Double
    public var classification: CompactClassification

    public init(count: Int = 0, logicalSize: Int64 = 0, allocatedSize: Int64 = 0, newestModified: Double = 0, classification: CompactClassification = .unclassified) {
        self.count = count
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.newestModified = newestModified
        self.classification = classification
    }
}

/// Everything the scanner learned from listing one directory.
public struct DirectoryListing: Sendable {
    public var directory: NodeID
    public var entries: [NodeInsertion]
    /// One group per category of files below the retention threshold.
    public var smallItems: [SmallItemsSummary]
    public var markers: ProjectMarkers
    /// Flags (e.g. `.containsSensitiveItems`) to set on the directory and all of its ancestors.
    public var propagatingFlags: NodeFlags
    /// Classification of the directory itself, refined using what was found inside it.
    public var refinedClassification: CompactClassification?

    public init(
        directory: NodeID,
        entries: [NodeInsertion],
        smallItems: [SmallItemsSummary] = [],
        markers: ProjectMarkers = [],
        propagatingFlags: NodeFlags = [],
        refinedClassification: CompactClassification? = nil
    ) {
        self.directory = directory
        self.entries = entries
        self.smallItems = smallItems
        self.markers = markers
        self.propagatingFlags = propagatingFlags
        self.refinedClassification = refinedClassification
    }
}

/// Memory-efficient, thread-safe storage for a scanned file tree.
///
/// Nodes are stored as a structure of arrays indexed by `NodeID` (about 100 bytes per node).
/// Only folders and files above the retention threshold become nodes; smaller files are grouped
/// into one synthetic "smaller items" node per folder. Sizes, counts and newest-modification dates
/// propagate to ancestors as listings arrive, so partial results are always consistent.
public final class ScanTree: @unchecked Sendable {
    static let none = UInt32.max

    public let rootURL: URL
    public let rootPath: String

    private let lock = NSLock()

    // Structure of arrays. Guarded by `lock`.
    private var names: [String] = []
    private var parents: [UInt32] = []
    private var firstChild: [UInt32] = []
    private var nextSibling: [UInt32] = []
    private var flags: [NodeFlags] = []
    private var states: [ScanState] = []
    private var logical: [Int64] = []
    private var allocated: [Int64] = []
    private var fileCounts: [Int32] = []
    private var directoryCounts: [Int32] = []
    private var childCounts: [Int32] = []
    private var modified: [Double] = []
    private var newestModified: [Double] = []
    private var accessed: [Double] = []
    private var created: [Double] = []
    private var fileIdentifiers: [UInt64] = []
    private var classifications: [CompactClassification] = []
    private var markers: [ProjectMarkers] = []
    private var pendingChildren: [Int32] = []
    private var dirty: [Bool] = []
    private var dirtyList: [UInt32] = []

    private var categoryAllocated = [Int64](repeating: 0, count: 32)
    private var categoryLogical = [Int64](repeating: 0, count: 32)
    private var categoryItems = [Int](repeating: 0, count: 32)
    private var pendingDirectoryTotal = 0
    private var mutationGeneration: UInt64 = 0

    /// Creates a tree whose root node represents `rootURL`.
    public init(rootURL: URL, rootClassification: CompactClassification = .unclassified, rootModified: Double = 0) {
        self.rootURL = rootURL.standardizedFileURL
        self.rootPath = PathUtilities.standardized(rootURL.path)
        let rootName = rootPath == "/" ? "/" : (rootPath as NSString).lastPathComponent
        _ = appendLocked(
            name: rootName, parent: Self.none, flags: [.directory], state: .pending, logicalSize: 0, allocatedSize: 0,
            fileCount: 0, directoryCount: 0, modified: rootModified, accessed: 0, created: 0, fileIdentifier: 0,
            classification: rootClassification
        )
        pendingDirectoryTotal = 1
    }

    /// Rebuilds a tree from persisted rows (sorted by id, dense, root first).
    public init(rootURL: URL, restoring rows: [PersistedNode]) throws {
        self.rootURL = rootURL.standardizedFileURL
        self.rootPath = PathUtilities.standardized(rootURL.path)
        guard let first = rows.first, first.id == 0, first.parentID == PersistedNode.noParent else {
            throw ScanTreeError.invalidSnapshot("Missing root node")
        }
        reserveCapacity(rows.count)
        for (offset, row) in rows.enumerated() {
            guard row.id == UInt32(offset) else { throw ScanTreeError.invalidSnapshot("Non-dense node identifiers") }
            guard row.parentID == PersistedNode.noParent || row.parentID < row.id else {
                throw ScanTreeError.invalidSnapshot("Parent must precede child")
            }
            names.append(row.name)
            parents.append(row.parentID)
            firstChild.append(Self.none)
            nextSibling.append(Self.none)
            flags.append(row.flags)
            // Anything not final in a snapshot was interrupted.
            states.append(row.state.isFinal ? row.state : .partial)
            logical.append(row.logicalSize)
            allocated.append(row.allocatedSize)
            fileCounts.append(row.fileCount)
            directoryCounts.append(row.directoryCount)
            childCounts.append(row.childCount)
            modified.append(row.modified)
            newestModified.append(row.newestModified)
            accessed.append(row.accessed)
            created.append(row.created)
            fileIdentifiers.append(row.fileIdentifier)
            classifications.append(row.classification)
            markers.append(row.markers)
            pendingChildren.append(0)
            dirty.append(false)
            if row.parentID != PersistedNode.noParent && !row.flags.contains(.removed) {
                let parent = Int(row.parentID)
                nextSibling[offset] = firstChild[parent]
                firstChild[parent] = row.id
            }
            if !row.flags.contains(.removed) && !row.flags.contains(.directory) {
                attributeLocked(Int(row.id), sign: 1)
            }
        }
    }

    private func reserveCapacity(_ count: Int) {
        names.reserveCapacity(count)
        parents.reserveCapacity(count)
        firstChild.reserveCapacity(count)
        nextSibling.reserveCapacity(count)
        flags.reserveCapacity(count)
        states.reserveCapacity(count)
        logical.reserveCapacity(count)
        allocated.reserveCapacity(count)
        fileCounts.reserveCapacity(count)
        directoryCounts.reserveCapacity(count)
        childCounts.reserveCapacity(count)
        modified.reserveCapacity(count)
        newestModified.reserveCapacity(count)
        accessed.reserveCapacity(count)
        created.reserveCapacity(count)
        fileIdentifiers.reserveCapacity(count)
        classifications.reserveCapacity(count)
        markers.reserveCapacity(count)
        pendingChildren.reserveCapacity(count)
        dirty.reserveCapacity(count)
    }

    // MARK: - Mutation (scanner)

    /// Applies a directory listing. Returns the identifiers of the inserted entries, in order.
    @discardableResult
    public func apply(_ listing: DirectoryListing) -> [NodeID] {
        lock.lock()
        defer { lock.unlock() }
        let parent = listing.directory.rawValue
        let p = Int(parent)
        guard p < names.count, !flags[p].contains(.removed) else { return [] }

        var addedLogical: Int64 = 0
        var addedAllocated: Int64 = 0
        var addedFiles: Int32 = 0
        var addedDirectories: Int32 = 0
        var newest = 0.0
        var ids: [NodeID] = []
        ids.reserveCapacity(listing.entries.count)

        for entry in listing.entries {
            let isDirectory = entry.flags.contains(.directory)
            let id = appendLocked(
                name: entry.name, parent: parent, flags: entry.flags, state: entry.state,
                logicalSize: isDirectory ? 0 : entry.logicalSize, allocatedSize: isDirectory ? 0 : entry.allocatedSize,
                fileCount: isDirectory ? 0 : 1, directoryCount: 0, modified: entry.modified, accessed: entry.accessed,
                created: entry.created, fileIdentifier: entry.fileIdentifier, classification: entry.classification
            )
            ids.append(NodeID(rawValue: id))
            if isDirectory {
                addedDirectories += 1
                if entry.state == .pending {
                    pendingChildren[p] += 1
                    pendingDirectoryTotal += 1
                }
            } else {
                addedFiles += 1
                addedLogical += entry.logicalSize
                addedAllocated += entry.allocatedSize
                newest = max(newest, entry.modified)
                attributeLocked(Int(id), sign: 1)
            }
        }

        var smallCount = 0
        for small in listing.smallItems where small.count > 0 {
            let id = appendLocked(
                name: "", parent: parent, flags: [.smallItems], state: .complete, logicalSize: small.logicalSize,
                allocatedSize: small.allocatedSize, fileCount: Int32(clamping: small.count), directoryCount: 0,
                modified: small.newestModified, accessed: 0, created: 0, fileIdentifier: 0, classification: small.classification
            )
            smallCount += small.count
            addedFiles += Int32(clamping: small.count)
            addedLogical += small.logicalSize
            addedAllocated += small.allocatedSize
            newest = max(newest, small.newestModified)
            attributeLocked(Int(id), sign: 1)
        }

        childCounts[p] = Int32(clamping: listing.entries.count + smallCount)
        markers[p] = listing.markers
        if let refined = listing.refinedClassification {
            classifications[p] = refined
        }
        if states[p] == .pending {
            states[p] = .scanning
        }
        propagateLocked(
            from: p, logical: addedLogical, allocated: addedAllocated, files: addedFiles,
            directories: addedDirectories, newest: newest, flags: listing.propagatingFlags.intersection(.propagating)
        )
        markDirtyLocked(p)
        if pendingChildren[p] == 0 && states[p] == .scanning {
            finishDirectoryLocked(p, state: .complete)
        }
        mutationGeneration &+= 1
        return ids
    }

    /// Records that a pending directory could not be listed or was skipped.
    public func markUnlistable(_ id: NodeID, state: ScanState, adding extraFlags: NodeFlags = []) {
        precondition(state == .inaccessible || state == .skipped || state == .partial)
        lock.lock()
        defer { lock.unlock() }
        let index = id.index
        guard index < names.count, states[index] == .pending else { return }
        flags[index].formUnion(extraFlags)
        finishDirectoryLocked(index, state: state)
        mutationGeneration &+= 1
    }

    /// Marks everything that did not finish as partial (after cancellation or interruption).
    public func finalizeIncomplete() {
        lock.lock()
        defer { lock.unlock() }
        for index in states.indices where !states[index].isFinal {
            states[index] = .partial
            pendingChildren[index] = 0
            markDirtyLocked(index)
        }
        pendingDirectoryTotal = 0
        mutationGeneration &+= 1
    }

    /// Removes a node (e.g. after it was moved to the Trash) and subtracts its sizes from all ancestors.
    public func markRemoved(_ id: NodeID) {
        lock.lock()
        defer { lock.unlock() }
        let index = id.index
        guard index > 0, index < names.count, !flags[index].contains(.removed) else { return }
        detachLocked(index)
        mutationGeneration &+= 1
    }

    /// Clears a directory's contents so it can be scanned again. Returns `false` if the node cannot be rescanned.
    @discardableResult
    public func resetForRescan(_ id: NodeID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let index = id.index
        guard index < names.count, flags[index].contains(.directory), !flags[index].contains(.removed) else { return false }
        guard states[index].isFinal else { return false }

        var child = firstChild[index]
        while child != Self.none {
            let next = nextSibling[Int(child)]
            detachLocked(Int(child))
            child = next
        }
        childCounts[index] = 0
        markers[index] = []
        states[index] = .pending
        pendingChildren[index] = 0
        pendingDirectoryTotal += 1
        // Walk up: every ancestor that was final becomes "scanning" again and waits on the child below it.
        var ancestor = parents[index]
        while ancestor != Self.none {
            let a = Int(ancestor)
            pendingChildren[a] += 1
            guard states[a].isFinal else { break }
            states[a] = .scanning
            pendingDirectoryTotal += 1
            markDirtyLocked(a)
            ancestor = parents[a]
        }
        markDirtyLocked(index)
        mutationGeneration &+= 1
        return true
    }

    /// Replaces the stage-1 classification of a node (e.g. after targeted analysis).
    public func updateClassification(_ id: NodeID, _ classification: CompactClassification) {
        lock.lock()
        defer { lock.unlock() }
        let index = id.index
        guard index < names.count else { return }
        let isAttributed = !flags[index].contains(.directory) && !flags[index].contains(.removed)
        if isAttributed { attributeLocked(index, sign: -1) }
        classifications[index] = classification
        if isAttributed { attributeLocked(index, sign: 1) }
        markDirtyLocked(index)
        mutationGeneration &+= 1
    }

    // MARK: - Private mutation helpers

    private func appendLocked(
        name: String, parent: UInt32, flags nodeFlags: NodeFlags, state: ScanState, logicalSize: Int64, allocatedSize: Int64,
        fileCount: Int32, directoryCount: Int32, modified mtime: Double, accessed atime: Double, created ctime: Double,
        fileIdentifier: UInt64, classification: CompactClassification
    ) -> UInt32 {
        let id = UInt32(names.count)
        names.append(name)
        parents.append(parent)
        firstChild.append(Self.none)
        if parent != Self.none {
            nextSibling.append(firstChild[Int(parent)])
            firstChild[Int(parent)] = id
        } else {
            nextSibling.append(Self.none)
        }
        flags.append(nodeFlags)
        states.append(state)
        logical.append(logicalSize)
        allocated.append(allocatedSize)
        fileCounts.append(fileCount)
        directoryCounts.append(directoryCount)
        childCounts.append(0)
        modified.append(mtime)
        newestModified.append(mtime)
        accessed.append(atime)
        created.append(ctime)
        fileIdentifiers.append(fileIdentifier)
        classifications.append(classification)
        markers.append([])
        pendingChildren.append(0)
        dirty.append(true)
        dirtyList.append(id)
        return id
    }

    private func markDirtyLocked(_ index: Int) {
        if !dirty[index] {
            dirty[index] = true
            dirtyList.append(UInt32(index))
        }
    }

    private func propagateLocked(from index: Int, logical dl: Int64, allocated da: Int64, files df: Int32, directories dd: Int32, newest: Double, flags extra: NodeFlags) {
        var current = UInt32(index)
        while current != Self.none {
            let c = Int(current)
            logical[c] += dl
            allocated[c] += da
            fileCounts[c] += df
            directoryCounts[c] += dd
            if newest > newestModified[c] { newestModified[c] = newest }
            if !extra.isEmpty { flags[c].formUnion(extra) }
            markDirtyLocked(c)
            current = parents[c]
        }
    }

    private func finishDirectoryLocked(_ index: Int, state: ScanState) {
        var node = index
        var finalState = state
        while true {
            states[node] = finalState
            pendingChildren[node] = 0
            pendingDirectoryTotal = max(0, pendingDirectoryTotal - 1)
            markDirtyLocked(node)
            let parent = parents[node]
            guard parent != Self.none else { return }
            let p = Int(parent)
            pendingChildren[p] = max(0, pendingChildren[p] - 1)
            guard pendingChildren[p] == 0, states[p] == .scanning else { return }
            node = p
            finalState = .complete
        }
    }

    private func detachLocked(_ index: Int) {
        let isDirectory = flags[index].contains(.directory)
        // Subtract from ancestors.
        let dl = -logical[index]
        let da = -allocated[index]
        let df = -fileCounts[index]
        let dd = -(directoryCounts[index] + (isDirectory ? 1 : 0))
        if parents[index] != Self.none {
            let parent = Int(parents[index])
            propagateLocked(from: parent, logical: dl, allocated: da, files: df, directories: dd, newest: 0, flags: [])
            childCounts[parent] = max(0, childCounts[parent] - (flags[index].contains(.smallItems) ? Int32(clamping: fileCounts[index]) : 1))
            unlinkLocked(index, from: parent)
            // Non-final directories in the removed subtree no longer block their ancestors.
            var stack = [index]
            var nonFinal = 0
            while let n = stack.popLast() {
                if flags[n].contains(.directory) && !states[n].isFinal { nonFinal += 1 }
                var child = firstChild[n]
                while child != Self.none {
                    stack.append(Int(child))
                    child = nextSibling[Int(child)]
                }
            }
            pendingDirectoryTotal = max(0, pendingDirectoryTotal - nonFinal)
            if !states[index].isFinal {
                states[index] = .partial
                pendingChildren[parent] = max(0, pendingChildren[parent] - 1)
                if pendingChildren[parent] == 0 && states[parent] == .scanning {
                    finishDirectoryLocked(parent, state: .complete)
                }
            }
        }
        // Mark the subtree removed and remove its category attribution.
        var stack = [index]
        while let n = stack.popLast() {
            if !flags[n].contains(.directory) && !flags[n].contains(.removed) {
                attributeLocked(n, sign: -1)
            }
            flags[n].insert(.removed)
            if !states[n].isFinal { states[n] = .partial }
            markDirtyLocked(n)
            var child = firstChild[n]
            while child != Self.none {
                stack.append(Int(child))
                child = nextSibling[Int(child)]
            }
        }
    }

    private func unlinkLocked(_ index: Int, from parent: Int) {
        let target = UInt32(index)
        if firstChild[parent] == target {
            firstChild[parent] = nextSibling[index]
            return
        }
        var current = firstChild[parent]
        while current != Self.none {
            let next = nextSibling[Int(current)]
            if next == target {
                nextSibling[Int(current)] = nextSibling[index]
                return
            }
            current = next
        }
    }

    private func attributeLocked(_ index: Int, sign: Int64) {
        let code = Int(classifications[index].category.code)
        categoryAllocated[code] += sign * allocated[index]
        categoryLogical[code] += sign * logical[index]
        categoryItems[code] += Int(sign) * Int(fileCounts[index])
    }

    // MARK: - Queries

    /// Incremented on every mutation; cheap way for UI to detect changes.
    public var generation: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return mutationGeneration
    }

    public var nodeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return names.count
    }

    public var isComplete: Bool {
        lock.lock()
        defer { lock.unlock() }
        return states[0].isFinal
    }

    public var rootState: ScanState {
        lock.lock()
        defer { lock.unlock() }
        return states[0]
    }

    public var pendingDirectoryCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return pendingDirectoryTotal
    }

    /// Runs `body` with synchronized read access. `body` must not call back into the tree or escape the reader.
    public func read<T>(_ body: (ScanTreeReader) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(ScanTreeReader(tree: self))
    }

    public func node(_ id: NodeID) -> FileNode? {
        read { $0.fileNode(id) }
    }

    public func children(of id: NodeID) -> [FileNode] {
        read { reader in reader.childIDs(of: id).compactMap { reader.fileNode($0) } }
    }

    public func path(of id: NodeID) -> String? {
        read { reader in reader.contains(id) ? reader.path(of: id) : nil }
    }

    public func ancestors(of id: NodeID) -> [FileNode] {
        read { reader in
            guard reader.contains(id) else { return [] }
            return reader.ancestorIDs(of: id).compactMap { reader.fileNode($0) }
        }
    }

    /// Finds a node by absolute path.
    public func nodeID(forPath path: String) -> NodeID? {
        let standardized = PathUtilities.standardized(path)
        guard let components = PathUtilities.relativeComponents(of: standardized, to: rootPath) else { return nil }
        return read { reader in
            var current = NodeID.root
            for component in components {
                guard let next = reader.childIDs(of: current).first(where: { reader.name(of: $0) == component })
                    ?? reader.childIDs(of: current).first(where: { reader.name(of: $0).caseInsensitiveCompare(component) == .orderedSame })
                else { return nil }
                current = next
            }
            return current
        }
    }

    /// Case-insensitive name search over retained nodes.
    public func search(_ text: String, limit: Int = 200) -> [FileNode] {
        let needle = text.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        return read { reader in
            var matches: [(NodeID, Int64)] = []
            for index in 1..<reader.count {
                let id = NodeID(index)
                guard !reader.flags(of: id).contains(.removed), !reader.flags(of: id).contains(.smallItems) else { continue }
                if reader.name(of: id).range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                    matches.append((id, reader.allocatedSize(of: id)))
                }
            }
            return matches.sorted { $0.1 > $1.1 }.prefix(limit).compactMap { reader.fileNode($0.0) }
        }
    }

    public func categoryAggregates() -> [CategoryAggregate] {
        lock.lock()
        defer { lock.unlock() }
        return categoryAggregatesLocked()
    }

    private func categoryAggregatesLocked() -> [CategoryAggregate] {
        FileCategory.allCases.compactMap { category in
            let code = Int(category.code)
            guard categoryItems[code] > 0 || categoryAllocated[code] > 0 else { return nil }
            return CategoryAggregate(
                category: category, allocatedBytes: categoryAllocated[code], logicalBytes: categoryLogical[code], itemCount: categoryItems[code]
            )
        }
        .sorted { $0.allocatedBytes > $1.allocatedBytes }
    }

    public func summary(issueCount: Int = 0, issueCounts: [String: Int] = [:]) -> ScanSummary {
        lock.lock()
        defer { lock.unlock() }
        return ScanSummary(
            logicalBytes: logical[0], allocatedBytes: allocated[0], fileCount: Int(fileCounts[0]),
            directoryCount: Int(directoryCounts[0]), retainedNodeCount: names.count, issueCount: issueCount,
            issueCounts: issueCounts, categories: categoryAggregatesLocked()
        )
    }

    // MARK: - Persistence support

    /// Returns rows for every node changed since the previous call and clears the change set.
    public func drainChangedNodes() -> [PersistedNode] {
        lock.lock()
        defer { lock.unlock() }
        let ids = dirtyList
        dirtyList.removeAll(keepingCapacity: true)
        return ids.map { id in
            dirty[Int(id)] = false
            return persistedLocked(Int(id))
        }
    }

    public func allPersistedNodes() -> [PersistedNode] {
        lock.lock()
        defer { lock.unlock() }
        return names.indices.map(persistedLocked)
    }

    private func persistedLocked(_ index: Int) -> PersistedNode {
        PersistedNode(
            id: UInt32(index), parentID: parents[index], name: names[index], flags: flags[index], state: states[index],
            logicalSize: logical[index], allocatedSize: allocated[index], fileCount: fileCounts[index],
            directoryCount: directoryCounts[index], childCount: childCounts[index], modified: modified[index],
            newestModified: newestModified[index], accessed: accessed[index], created: created[index],
            fileIdentifier: fileIdentifiers[index], classification: classifications[index], markers: markers[index]
        )
    }

    // MARK: - Reader

    /// Synchronized read-only view. Only valid inside `ScanTree.read`.
    public struct ScanTreeReader {
        fileprivate let tree: ScanTree

        public var count: Int { tree.names.count }
        public var rootPath: String { tree.rootPath }

        public func contains(_ id: NodeID) -> Bool { id.index < tree.names.count }
        public func name(of id: NodeID) -> String { tree.names[id.index] }
        public func parent(of id: NodeID) -> NodeID? {
            let p = tree.parents[id.index]
            return p == ScanTree.none ? nil : NodeID(rawValue: p)
        }
        public func flags(of id: NodeID) -> NodeFlags { tree.flags[id.index] }
        public func state(of id: NodeID) -> ScanState { tree.states[id.index] }
        public func logicalSize(of id: NodeID) -> Int64 { tree.logical[id.index] }
        public func allocatedSize(of id: NodeID) -> Int64 { tree.allocated[id.index] }
        public func size(of id: NodeID, mode: SizeMode) -> Int64 { mode == .allocated ? allocatedSize(of: id) : logicalSize(of: id) }
        public func fileCount(of id: NodeID) -> Int { Int(tree.fileCounts[id.index]) }
        public func childCount(of id: NodeID) -> Int { Int(tree.childCounts[id.index]) }
        public func modified(of id: NodeID) -> Date? { Date(storedInterval: tree.modified[id.index]) }
        public func newestModified(of id: NodeID) -> Date? { Date(storedInterval: tree.newestModified[id.index]) }
        public func accessed(of id: NodeID) -> Date? { Date(storedInterval: tree.accessed[id.index]) }
        public func created(of id: NodeID) -> Date? { Date(storedInterval: tree.created[id.index]) }
        public func fileIdentifier(of id: NodeID) -> UInt64 { tree.fileIdentifiers[id.index] }
        public func classification(of id: NodeID) -> CompactClassification { tree.classifications[id.index] }
        public func markers(of id: NodeID) -> ProjectMarkers { tree.markers[id.index] }
        public func isRemoved(_ id: NodeID) -> Bool { tree.flags[id.index].contains(.removed) }

        public func childIDs(of id: NodeID) -> [NodeID] {
            var result: [NodeID] = []
            var child = tree.firstChild[id.index]
            while child != ScanTree.none {
                result.append(NodeID(rawValue: child))
                child = tree.nextSibling[Int(child)]
            }
            return result
        }

        public func depth(of id: NodeID) -> Int {
            var depth = 0
            var current = tree.parents[id.index]
            while current != ScanTree.none {
                depth += 1
                current = tree.parents[Int(current)]
            }
            return depth
        }

        /// Root first, `id` last.
        public func ancestorIDs(of id: NodeID) -> [NodeID] {
            var chain: [NodeID] = [id]
            var current = tree.parents[id.index]
            while current != ScanTree.none {
                chain.append(NodeID(rawValue: current))
                current = tree.parents[Int(current)]
            }
            return chain.reversed()
        }

        public func path(of id: NodeID) -> String {
            if tree.flags[id.index].contains(.smallItems), let parent = parent(of: id) {
                return path(of: parent)
            }
            var components: [String] = []
            var current = UInt32(id.index)
            while current != ScanTree.none, current != 0 {
                components.append(tree.names[Int(current)])
                current = tree.parents[Int(current)]
            }
            var path = tree.rootPath
            for component in components.reversed() {
                path = PathUtilities.appending(component, to: path)
            }
            return path
        }

        public func fileNode(_ id: NodeID) -> FileNode? {
            guard contains(id) else { return nil }
            let index = id.index
            let nodeFlags = tree.flags[index]
            let kind = nodeFlags.kind
            let classification = tree.classifications[index]
            let displayName: String
            if kind == .smallItems {
                displayName = L10n.format("node.smallItems", "%ld smaller items", Int(tree.fileCounts[index]))
            } else {
                displayName = tree.names[index]
            }
            let parentID = parent(of: id)
            return FileNode(
                id: id,
                parentID: parentID,
                url: URL(fileURLWithPath: path(of: id), isDirectory: kind.isContainer || kind == .smallItems),
                name: displayName,
                kind: kind,
                flags: nodeFlags,
                byteSize: tree.logical[index],
                allocatedByteSize: tree.allocated[index],
                childCount: Int(tree.childCounts[index]),
                fileCount: Int(tree.fileCounts[index]),
                modifiedAt: Date(storedInterval: tree.modified[index]),
                newestModifiedAt: Date(storedInterval: tree.newestModified[index]),
                accessedAt: Date(storedInterval: tree.accessed[index]),
                createdAt: Date(storedInterval: tree.created[index]),
                category: classification.category,
                compactClassification: classification,
                isProtected: classification.safety == .protected,
                scanState: tree.states[index],
                depth: depth(of: id)
            )
        }
    }
}

public enum ScanTreeError: Error, LocalizedError, Equatable {
    case invalidSnapshot(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSnapshot(let reason):
            L10n.format("error.snapshot", "The saved scan could not be loaded (%@). Run a new scan.", reason)
        }
    }
}
