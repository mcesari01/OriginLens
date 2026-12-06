import Foundation

/// Row representation of a scan tree node, used by persistence.
public struct PersistedNode: Codable, Sendable, Hashable {
    public static let noParent = UInt32.max

    public var id: UInt32
    public var parentID: UInt32
    public var name: String
    public var flags: NodeFlags
    public var state: ScanState
    public var logicalSize: Int64
    public var allocatedSize: Int64
    public var fileCount: Int32
    public var directoryCount: Int32
    public var childCount: Int32
    public var modified: Double
    public var newestModified: Double
    public var accessed: Double
    public var created: Double
    public var fileIdentifier: UInt64
    public var classification: CompactClassification
    public var markers: ProjectMarkers

    public init(
        id: UInt32,
        parentID: UInt32,
        name: String,
        flags: NodeFlags,
        state: ScanState,
        logicalSize: Int64,
        allocatedSize: Int64,
        fileCount: Int32,
        directoryCount: Int32,
        childCount: Int32,
        modified: Double,
        newestModified: Double,
        accessed: Double,
        created: Double,
        fileIdentifier: UInt64,
        classification: CompactClassification,
        markers: ProjectMarkers
    ) {
        self.id = id
        self.parentID = parentID
        self.name = name
        self.flags = flags
        self.state = state
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.fileCount = fileCount
        self.directoryCount = directoryCount
        self.childCount = childCount
        self.modified = modified
        self.newestModified = newestModified
        self.accessed = accessed
        self.created = created
        self.fileIdentifier = fileIdentifier
        self.classification = classification
        self.markers = markers
    }
}

/// Stores scan sessions and their node snapshots.
public protocol ScanSessionRepository: Sendable {
    func createSession(_ session: ScanSession) async throws
    func updateSession(_ session: ScanSession) async throws
    /// Inserts or replaces node rows. Must be atomic per call.
    func upsertNodes(_ nodes: [PersistedNode], sessionID: UUID) async throws
    func loadNodes(sessionID: UUID) async throws -> [PersistedNode]
    func saveIssues(_ issues: [ScanIssue], sessionID: UUID) async throws
    func loadIssues(sessionID: UUID) async throws -> [ScanIssue]
    func session(id: UUID) async throws -> ScanSession?
    func sessions(limit: Int) async throws -> [ScanSession]
    func deleteSession(id: UUID) async throws
    /// Marks sessions left `inProgress` by a previous run as `interrupted`. Returns how many were changed.
    func recoverInterruptedSessions() async throws -> Int
    /// Removes node data of all but the newest `count` sessions (summaries are kept).
    func pruneNodeData(keepingLatest count: Int) async throws
}

/// Stores cleanup operations and their write-ahead journal.
public protocol CleanupJournalRepository: Sendable {
    func createOperation(_ operation: CleanupOperation) async throws
    func updateOperation(_ operation: CleanupOperation) async throws
    func upsertEntry(_ entry: CleanupJournalEntry) async throws
    func operations(limit: Int) async throws -> [CleanupOperation]
    func entries(operationID: UUID) async throws -> [CleanupJournalEntry]
    func entries(status: CleanupEntryStatus) async throws -> [CleanupJournalEntry]
}

public struct FileHashRecord: Codable, Sendable, Hashable {
    public var path: String
    public var fileIdentifier: UInt64
    public var size: Int64
    public var modified: Double
    public var partialHash: String?
    public var fullHash: String?

    public init(path: String, fileIdentifier: UInt64, size: Int64, modified: Double, partialHash: String?, fullHash: String?) {
        self.path = path
        self.fileIdentifier = fileIdentifier
        self.size = size
        self.modified = modified
        self.partialHash = partialHash
        self.fullHash = fullHash
    }

    /// Whether the cached record still describes the file on disk.
    public func matches(fileIdentifier: UInt64, size: Int64, modified: Double) -> Bool {
        self.fileIdentifier == fileIdentifier && self.size == size && abs(self.modified - modified) < 0.001
    }
}

/// Reuses content hashes between duplicate analyses.
public protocol FileHashCacheRepository: Sendable {
    func records(forPaths paths: [String]) async throws -> [String: FileHashRecord]
    func store(_ records: [FileHashRecord]) async throws
}

public protocol SettingsRepository: Sendable {
    func load() -> UserSettings
    func save(_ settings: UserSettings)
}

/// Persists security-scoped bookmarks for folders the user granted access to.
public protocol BookmarkStore: Sendable {
    func bookmarkData(forPath path: String) -> Data?
    func saveBookmarkData(_ data: Data, forPath path: String)
    func removeBookmark(forPath path: String)
    func bookmarkedPaths() -> [String]
}
