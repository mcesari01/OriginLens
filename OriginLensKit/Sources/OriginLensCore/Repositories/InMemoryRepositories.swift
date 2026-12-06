import Foundation
import os

/// In-memory implementations used by tests, previews and UI-test mode.
public actor InMemoryScanSessionRepository: ScanSessionRepository {
    private var sessionsByID: [UUID: ScanSession] = [:]
    private var nodesBySession: [UUID: [UInt32: PersistedNode]] = [:]
    private var issuesBySession: [UUID: [ScanIssue]] = [:]

    public init() {}

    public func createSession(_ session: ScanSession) async throws {
        sessionsByID[session.id] = session
    }

    public func updateSession(_ session: ScanSession) async throws {
        sessionsByID[session.id] = session
    }

    public func upsertNodes(_ nodes: [PersistedNode], sessionID: UUID) async throws {
        var existing = nodesBySession[sessionID] ?? [:]
        for node in nodes { existing[node.id] = node }
        nodesBySession[sessionID] = existing
    }

    public func loadNodes(sessionID: UUID) async throws -> [PersistedNode] {
        (nodesBySession[sessionID] ?? [:]).values.sorted { $0.id < $1.id }
    }

    public func saveIssues(_ issues: [ScanIssue], sessionID: UUID) async throws {
        issuesBySession[sessionID] = issues
    }

    public func loadIssues(sessionID: UUID) async throws -> [ScanIssue] {
        issuesBySession[sessionID] ?? []
    }

    public func session(id: UUID) async throws -> ScanSession? {
        sessionsByID[id]
    }

    public func sessions(limit: Int) async throws -> [ScanSession] {
        Array(sessionsByID.values.sorted { $0.startedAt > $1.startedAt }.prefix(limit))
    }

    public func deleteSession(id: UUID) async throws {
        sessionsByID[id] = nil
        nodesBySession[id] = nil
        issuesBySession[id] = nil
    }

    public func recoverInterruptedSessions() async throws -> Int {
        var count = 0
        for (id, var session) in sessionsByID where session.state == .inProgress {
            session.state = .interrupted
            sessionsByID[id] = session
            count += 1
        }
        return count
    }

    public func pruneNodeData(keepingLatest count: Int) async throws {
        let keep = Set(sessionsByID.values.sorted { $0.startedAt > $1.startedAt }.prefix(count).map(\.id))
        for id in nodesBySession.keys where !keep.contains(id) {
            nodesBySession[id] = nil
        }
    }

    public func removeAll() {
        sessionsByID = [:]
        nodesBySession = [:]
        issuesBySession = [:]
    }
}

public actor InMemoryCleanupJournalRepository: CleanupJournalRepository {
    private var operationsByID: [UUID: CleanupOperation] = [:]
    private var entriesByID: [UUID: CleanupJournalEntry] = [:]

    public init() {}

    public func createOperation(_ operation: CleanupOperation) async throws {
        operationsByID[operation.id] = operation
    }

    public func updateOperation(_ operation: CleanupOperation) async throws {
        operationsByID[operation.id] = operation
    }

    public func upsertEntry(_ entry: CleanupJournalEntry) async throws {
        entriesByID[entry.id] = entry
    }

    public func operations(limit: Int) async throws -> [CleanupOperation] {
        Array(operationsByID.values.sorted { $0.createdAt > $1.createdAt }.prefix(limit))
    }

    public func entries(operationID: UUID) async throws -> [CleanupJournalEntry] {
        entriesByID.values.filter { $0.operationID == operationID }.sorted { $0.originalPath < $1.originalPath }
    }

    public func entries(status: CleanupEntryStatus) async throws -> [CleanupJournalEntry] {
        entriesByID.values.filter { $0.status == status }.sorted { $0.updatedAt < $1.updatedAt }
    }

    public func removeAll() {
        operationsByID = [:]
        entriesByID = [:]
    }
}

public actor InMemoryFileHashCache: FileHashCacheRepository {
    private var recordsByPath: [String: FileHashRecord] = [:]

    public init() {}

    public func records(forPaths paths: [String]) async throws -> [String: FileHashRecord] {
        var result: [String: FileHashRecord] = [:]
        for path in paths {
            if let record = recordsByPath[path] { result[path] = record }
        }
        return result
    }

    public func store(_ records: [FileHashRecord]) async throws {
        for record in records { recordsByPath[record.path] = record }
    }

    public func removeAll() {
        recordsByPath = [:]
    }
}

public final class InMemorySettingsRepository: SettingsRepository, Sendable {
    private let state: OSAllocatedUnfairLock<UserSettings>

    public init(_ settings: UserSettings = UserSettings()) {
        state = OSAllocatedUnfairLock(initialState: settings)
    }

    public func load() -> UserSettings {
        state.withLock { $0 }
    }

    public func save(_ settings: UserSettings) {
        state.withLock { $0 = settings }
    }
}

public final class InMemoryBookmarkStore: BookmarkStore, Sendable {
    private let state = OSAllocatedUnfairLock(initialState: [String: Data]())

    public init() {}

    public func bookmarkData(forPath path: String) -> Data? {
        state.withLock { $0[path] }
    }

    public func saveBookmarkData(_ data: Data, forPath path: String) {
        state.withLock { $0[path] = data }
    }

    public func removeBookmark(forPath path: String) {
        state.withLock { $0[path] = nil }
    }

    public func bookmarkedPaths() -> [String] {
        state.withLock { $0.keys.sorted() }
    }
}
