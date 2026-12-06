import Foundation
import OriginLensCore
import SQLite3

/// Local SQLite database for scan sessions, node snapshots, cleanup journals and cached hashes.
///
/// Security decision: the database lives in the app's Application Support folder (inside the sandbox
/// container), is never uploaded, and can be erased from Settings › Privacy. Writes use WAL journaling and
/// one transaction per batch, so a crash leaves the last committed, consistent snapshot.
public actor SQLiteStore: ScanSessionRepository, CleanupJournalRepository, FileHashCacheRepository {
    public static let schemaVersion = 1

    private let connection: SQLiteConnection
    public nonisolated let url: URL?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Opens (or creates) the database. Pass `nil` for an in-memory database.
    public init(url: URL?) throws {
        self.url = url
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        connection = try SQLiteConnection(path: url?.path ?? ":memory:")
        try Self.configure(connection, inMemory: url == nil)
    }

    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("OriginLens", isDirectory: true).appendingPathComponent("OriginLens.sqlite")
    }

    private static func configure(_ connection: SQLiteConnection, inMemory: Bool) throws {
        if !inMemory {
            try connection.execute("PRAGMA journal_mode = WAL")
        }
        try connection.execute("PRAGMA synchronous = NORMAL")
        try connection.execute("PRAGMA foreign_keys = ON")
        let version = try connection.statement("PRAGMA user_version")
        let current = try version.step() ? Int(version.int64(0)) : 0
        version.reset()
        guard current < schemaVersion else { return }
        do {
            try connection.transaction {
                try connection.execute("""
                CREATE TABLE IF NOT EXISTS scan_session (
                    id TEXT PRIMARY KEY,
                    started_at REAL NOT NULL,
                    finished_at REAL,
                    state TEXT NOT NULL,
                    scope_json BLOB NOT NULL,
                    summary_json BLOB NOT NULL,
                    volume_json BLOB,
                    rule_catalog_version INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS scan_node (
                    session_id TEXT NOT NULL REFERENCES scan_session(id) ON DELETE CASCADE,
                    id INTEGER NOT NULL,
                    parent_id INTEGER NOT NULL,
                    name TEXT NOT NULL,
                    flags INTEGER NOT NULL,
                    state INTEGER NOT NULL,
                    logical_size INTEGER NOT NULL,
                    allocated_size INTEGER NOT NULL,
                    file_count INTEGER NOT NULL,
                    directory_count INTEGER NOT NULL,
                    child_count INTEGER NOT NULL,
                    modified REAL NOT NULL,
                    newest_modified REAL NOT NULL,
                    accessed REAL NOT NULL,
                    created REAL NOT NULL,
                    file_identifier INTEGER NOT NULL,
                    rule_index INTEGER NOT NULL,
                    category INTEGER NOT NULL,
                    safety INTEGER NOT NULL,
                    confidence INTEGER NOT NULL,
                    traits INTEGER NOT NULL,
                    markers INTEGER NOT NULL,
                    PRIMARY KEY (session_id, id)
                ) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS scan_issue (
                    session_id TEXT NOT NULL REFERENCES scan_session(id) ON DELETE CASCADE,
                    id TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    path TEXT NOT NULL,
                    detail TEXT,
                    PRIMARY KEY (session_id, id)
                );
                CREATE TABLE IF NOT EXISTS cleanup_operation (
                    id TEXT PRIMARY KEY,
                    created_at REAL NOT NULL,
                    finished_at REAL,
                    state TEXT NOT NULL,
                    is_dry_run INTEGER NOT NULL,
                    planned_bytes INTEGER NOT NULL,
                    moved_bytes INTEGER NOT NULL,
                    item_count INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS cleanup_entry (
                    id TEXT PRIMARY KEY,
                    operation_id TEXT NOT NULL REFERENCES cleanup_operation(id) ON DELETE CASCADE,
                    original_path TEXT NOT NULL,
                    trash_path TEXT,
                    allocated_bytes INTEGER NOT NULL,
                    category TEXT NOT NULL,
                    safety INTEGER NOT NULL,
                    rule_identifier TEXT,
                    explanation TEXT NOT NULL,
                    status TEXT NOT NULL,
                    message TEXT,
                    updated_at REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS cleanup_entry_operation ON cleanup_entry(operation_id);
                CREATE INDEX IF NOT EXISTS cleanup_entry_status ON cleanup_entry(status);
                CREATE TABLE IF NOT EXISTS file_hash (
                    path TEXT PRIMARY KEY,
                    file_identifier INTEGER NOT NULL,
                    size INTEGER NOT NULL,
                    modified REAL NOT NULL,
                    partial_hash TEXT,
                    full_hash TEXT
                );
                PRAGMA user_version = \(schemaVersion);
                """)
            }
        } catch {
            throw SQLiteError.migrationFailed(error.localizedDescription)
        }
    }

    // MARK: - ScanSessionRepository

    public func createSession(_ session: ScanSession) throws {
        try writeSession(session)
    }

    public func updateSession(_ session: ScanSession) throws {
        try writeSession(session)
    }

    private func writeSession(_ session: ScanSession) throws {
        let statement = try connection.statement("""
        INSERT INTO scan_session (id, started_at, finished_at, state, scope_json, summary_json, volume_json, rule_catalog_version)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
        ON CONFLICT(id) DO UPDATE SET finished_at = excluded.finished_at, state = excluded.state,
            scope_json = excluded.scope_json, summary_json = excluded.summary_json, volume_json = excluded.volume_json,
            rule_catalog_version = excluded.rule_catalog_version
        """)
        statement.bind(1, session.id.uuidString)
        statement.bind(2, session.startedAt.timeIntervalSinceReferenceDate)
        statement.bind(3, session.finishedAt?.timeIntervalSinceReferenceDate)
        statement.bind(4, session.state.rawValue)
        statement.bind(5, try encoder.encode(session.scope))
        statement.bind(6, try encoder.encode(session.summary))
        statement.bind(7, try session.volume.map { try encoder.encode($0) })
        statement.bind(8, session.ruleCatalogVersion)
        try statement.run()
    }

    public func upsertNodes(_ nodes: [PersistedNode], sessionID: UUID) throws {
        guard !nodes.isEmpty else { return }
        let session = sessionID.uuidString
        try connection.transaction {
            let statement = try connection.statement("""
            INSERT OR REPLACE INTO scan_node (session_id, id, parent_id, name, flags, state, logical_size, allocated_size,
                file_count, directory_count, child_count, modified, newest_modified, accessed, created, file_identifier,
                rule_index, category, safety, confidence, traits, markers)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21, ?22)
            """)
            for node in nodes {
                statement.bind(1, session)
                statement.bind(2, Int64(node.id))
                statement.bind(3, Int64(node.parentID))
                statement.bind(4, node.name)
                statement.bind(5, Int64(node.flags.rawValue))
                statement.bind(6, Int64(node.state.rawValue))
                statement.bind(7, node.logicalSize)
                statement.bind(8, node.allocatedSize)
                statement.bind(9, Int64(node.fileCount))
                statement.bind(10, Int64(node.directoryCount))
                statement.bind(11, Int64(node.childCount))
                statement.bind(12, node.modified)
                statement.bind(13, node.newestModified)
                statement.bind(14, node.accessed)
                statement.bind(15, node.created)
                statement.bind(16, Int64(bitPattern: node.fileIdentifier))
                statement.bind(17, Int64(node.classification.ruleIndex))
                statement.bind(18, Int64(node.classification.category.code))
                statement.bind(19, Int64(node.classification.safety.rawValue))
                statement.bind(20, Int64(node.classification.confidencePercent))
                statement.bind(21, Int64(node.classification.traits.rawValue))
                statement.bind(22, Int64(node.markers.rawValue))
                try statement.run()
            }
        }
    }

    public func loadNodes(sessionID: UUID) throws -> [PersistedNode] {
        let statement = try connection.statement("""
        SELECT id, parent_id, name, flags, state, logical_size, allocated_size, file_count, directory_count, child_count,
            modified, newest_modified, accessed, created, file_identifier, rule_index, category, safety, confidence, traits, markers
        FROM scan_node WHERE session_id = ?1 ORDER BY id
        """)
        statement.bind(1, sessionID.uuidString)
        var nodes: [PersistedNode] = []
        while try statement.step() {
            nodes.append(PersistedNode(
                id: UInt32(truncatingIfNeeded: statement.int64(0)),
                parentID: UInt32(truncatingIfNeeded: statement.int64(1)),
                name: statement.string(2) ?? "",
                flags: NodeFlags(rawValue: UInt16(truncatingIfNeeded: statement.int64(3))),
                state: ScanState(rawValue: UInt8(truncatingIfNeeded: statement.int64(4))) ?? .partial,
                logicalSize: statement.int64(5),
                allocatedSize: statement.int64(6),
                fileCount: Int32(truncatingIfNeeded: statement.int64(7)),
                directoryCount: Int32(truncatingIfNeeded: statement.int64(8)),
                childCount: Int32(truncatingIfNeeded: statement.int64(9)),
                modified: statement.double(10),
                newestModified: statement.double(11),
                accessed: statement.double(12),
                created: statement.double(13),
                fileIdentifier: UInt64(bitPattern: statement.int64(14)),
                classification: CompactClassification(
                    ruleIndex: UInt16(truncatingIfNeeded: statement.int64(15)),
                    category: FileCategory(code: UInt8(truncatingIfNeeded: statement.int64(16))),
                    safety: SafetyLevel(rawValue: UInt8(truncatingIfNeeded: statement.int64(17))) ?? .unknown,
                    confidencePercent: UInt8(truncatingIfNeeded: statement.int64(18)),
                    traits: ClassificationTraits(rawValue: UInt8(truncatingIfNeeded: statement.int64(19)))
                ),
                markers: ProjectMarkers(rawValue: UInt32(truncatingIfNeeded: statement.int64(20)))
            ))
        }
        return nodes
    }

    public func saveIssues(_ issues: [ScanIssue], sessionID: UUID) throws {
        let session = sessionID.uuidString
        try connection.transaction {
            let delete = try connection.statement("DELETE FROM scan_issue WHERE session_id = ?1")
            delete.bind(1, session)
            try delete.run()
            let insert = try connection.statement("INSERT OR REPLACE INTO scan_issue (session_id, id, kind, path, detail) VALUES (?1, ?2, ?3, ?4, ?5)")
            for issue in issues {
                insert.bind(1, session)
                insert.bind(2, issue.id.uuidString)
                insert.bind(3, issue.kind.rawValue)
                insert.bind(4, issue.path)
                insert.bind(5, issue.detail)
                try insert.run()
            }
        }
    }

    public func loadIssues(sessionID: UUID) throws -> [ScanIssue] {
        let statement = try connection.statement("SELECT id, kind, path, detail FROM scan_issue WHERE session_id = ?1")
        statement.bind(1, sessionID.uuidString)
        var issues: [ScanIssue] = []
        while try statement.step() {
            guard let kind = statement.string(1).flatMap(ScanIssue.Kind.init(rawValue:)) else { continue }
            issues.append(ScanIssue(
                id: statement.string(0).flatMap(UUID.init(uuidString:)) ?? UUID(), kind: kind,
                path: statement.string(2) ?? "", detail: statement.string(3)
            ))
        }
        return issues
    }

    public func session(id: UUID) throws -> ScanSession? {
        let statement = try connection.statement("""
        SELECT id, started_at, finished_at, state, scope_json, summary_json, volume_json, rule_catalog_version
        FROM scan_session WHERE id = ?1
        """)
        statement.bind(1, id.uuidString)
        defer { statement.reset() }
        return try statement.step() ? decodeSession(statement) : nil
    }

    public func sessions(limit: Int) throws -> [ScanSession] {
        let statement = try connection.statement("""
        SELECT id, started_at, finished_at, state, scope_json, summary_json, volume_json, rule_catalog_version
        FROM scan_session ORDER BY started_at DESC LIMIT ?1
        """)
        statement.bind(1, limit)
        var result: [ScanSession] = []
        while try statement.step() {
            if let session = decodeSession(statement) { result.append(session) }
        }
        return result
    }

    private func decodeSession(_ statement: SQLiteConnection.Statement) -> ScanSession? {
        guard let id = statement.string(0).flatMap(UUID.init(uuidString:)),
              let state = statement.string(3).flatMap(ScanSessionState.init(rawValue:)),
              let scopeData = statement.data(4), let scope = try? decoder.decode(ScanScope.self, from: scopeData) else { return nil }
        let summary = statement.data(5).flatMap { try? decoder.decode(ScanSummary.self, from: $0) } ?? ScanSummary()
        let volume = statement.data(6).flatMap { try? decoder.decode(VolumeInfo.self, from: $0) }
        return ScanSession(
            id: id, scope: scope, startedAt: Date(timeIntervalSinceReferenceDate: statement.double(1)),
            finishedAt: statement.optionalDouble(2).map(Date.init(timeIntervalSinceReferenceDate:)), state: state,
            summary: summary, ruleCatalogVersion: Int(statement.int64(7)), volume: volume
        )
    }

    public func deleteSession(id: UUID) throws {
        let statement = try connection.statement("DELETE FROM scan_session WHERE id = ?1")
        statement.bind(1, id.uuidString)
        try statement.run()
    }

    public func recoverInterruptedSessions() throws -> Int {
        let statement = try connection.statement("UPDATE scan_session SET state = ?1 WHERE state = ?2")
        statement.bind(1, ScanSessionState.interrupted.rawValue)
        statement.bind(2, ScanSessionState.inProgress.rawValue)
        try statement.run()
        return Int(sqlite3Changes())
    }

    public func pruneNodeData(keepingLatest count: Int) throws {
        let statement = try connection.statement("""
        DELETE FROM scan_node WHERE session_id NOT IN (SELECT id FROM scan_session ORDER BY started_at DESC LIMIT ?1)
        """)
        statement.bind(1, count)
        try statement.run()
    }

    /// Erases every stored scan, journal entry and hash (Settings › Privacy › Delete local data).
    public func eraseAllData() throws {
        try connection.transaction {
            try connection.execute("DELETE FROM scan_node; DELETE FROM scan_issue; DELETE FROM scan_session; DELETE FROM cleanup_entry; DELETE FROM cleanup_operation; DELETE FROM file_hash;")
        }
        try connection.execute("VACUUM")
        // VACUUM goes through the write-ahead log. Checkpointing into the database and truncating the log leaves no
        // copy of the erased records behind in it.
        if url != nil {
            try connection.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }

    private func sqlite3Changes() -> Int32 {
        guard let handle = connection.handle else { return 0 }
        return sqlite3_changes(handle)
    }

    // MARK: - CleanupJournalRepository

    public func createOperation(_ operation: CleanupOperation) throws {
        try writeOperation(operation)
    }

    public func updateOperation(_ operation: CleanupOperation) throws {
        try writeOperation(operation)
    }

    private func writeOperation(_ operation: CleanupOperation) throws {
        let statement = try connection.statement("""
        INSERT INTO cleanup_operation (id, created_at, finished_at, state, is_dry_run, planned_bytes, moved_bytes, item_count)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
        ON CONFLICT(id) DO UPDATE SET finished_at = excluded.finished_at, state = excluded.state,
            moved_bytes = excluded.moved_bytes, item_count = excluded.item_count, planned_bytes = excluded.planned_bytes
        """)
        statement.bind(1, operation.id.uuidString)
        statement.bind(2, operation.createdAt.timeIntervalSinceReferenceDate)
        statement.bind(3, operation.finishedAt?.timeIntervalSinceReferenceDate)
        statement.bind(4, operation.state.rawValue)
        statement.bind(5, operation.isDryRun ? 1 : 0)
        statement.bind(6, operation.plannedBytes)
        statement.bind(7, operation.movedBytes)
        statement.bind(8, operation.itemCount)
        try statement.run()
    }

    public func upsertEntry(_ entry: CleanupJournalEntry) throws {
        let statement = try connection.statement("""
        INSERT OR REPLACE INTO cleanup_entry (id, operation_id, original_path, trash_path, allocated_bytes, category, safety,
            rule_identifier, explanation, status, message, updated_at)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)
        """)
        statement.bind(1, entry.id.uuidString)
        statement.bind(2, entry.operationID.uuidString)
        statement.bind(3, entry.originalPath)
        statement.bind(4, entry.trashPath)
        statement.bind(5, entry.allocatedBytes)
        statement.bind(6, entry.category.rawValue)
        statement.bind(7, Int64(entry.safetyLevel.rawValue))
        statement.bind(8, entry.ruleIdentifier)
        statement.bind(9, entry.explanation)
        statement.bind(10, entry.status.rawValue)
        statement.bind(11, entry.message)
        statement.bind(12, entry.updatedAt.timeIntervalSinceReferenceDate)
        try statement.run()
    }

    public func operations(limit: Int) throws -> [CleanupOperation] {
        let statement = try connection.statement("""
        SELECT id, created_at, finished_at, state, is_dry_run, planned_bytes, moved_bytes, item_count
        FROM cleanup_operation ORDER BY created_at DESC LIMIT ?1
        """)
        statement.bind(1, limit)
        var result: [CleanupOperation] = []
        while try statement.step() {
            guard let id = statement.string(0).flatMap(UUID.init(uuidString:)),
                  let state = statement.string(3).flatMap(CleanupOperationState.init(rawValue:)) else { continue }
            result.append(CleanupOperation(
                id: id, createdAt: Date(timeIntervalSinceReferenceDate: statement.double(1)),
                finishedAt: statement.optionalDouble(2).map(Date.init(timeIntervalSinceReferenceDate:)), state: state,
                isDryRun: statement.int64(4) != 0, plannedBytes: statement.int64(5), movedBytes: statement.int64(6),
                itemCount: Int(statement.int64(7))
            ))
        }
        return result
    }

    public func entries(operationID: UUID) throws -> [CleanupJournalEntry] {
        let statement = try connection.statement(Self.entrySelect + " WHERE operation_id = ?1 ORDER BY original_path")
        statement.bind(1, operationID.uuidString)
        return try readEntries(statement)
    }

    public func entries(status: CleanupEntryStatus) throws -> [CleanupJournalEntry] {
        let statement = try connection.statement(Self.entrySelect + " WHERE status = ?1 ORDER BY updated_at")
        statement.bind(1, status.rawValue)
        return try readEntries(statement)
    }

    private static let entrySelect = """
    SELECT id, operation_id, original_path, trash_path, allocated_bytes, category, safety, rule_identifier, explanation,
        status, message, updated_at FROM cleanup_entry
    """

    private func readEntries(_ statement: SQLiteConnection.Statement) throws -> [CleanupJournalEntry] {
        var result: [CleanupJournalEntry] = []
        while try statement.step() {
            guard let id = statement.string(0).flatMap(UUID.init(uuidString:)),
                  let operation = statement.string(1).flatMap(UUID.init(uuidString:)),
                  let status = statement.string(9).flatMap(CleanupEntryStatus.init(rawValue:)) else { continue }
            result.append(CleanupJournalEntry(
                id: id, operationID: operation, originalPath: statement.string(2) ?? "", trashPath: statement.string(3),
                allocatedBytes: statement.int64(4),
                category: statement.string(5).flatMap(FileCategory.init(rawValue:)) ?? .unknown,
                safetyLevel: SafetyLevel(rawValue: UInt8(truncatingIfNeeded: statement.int64(6))) ?? .unknown,
                ruleIdentifier: statement.string(7), explanation: statement.string(8) ?? "", status: status,
                message: statement.string(10), updatedAt: Date(timeIntervalSinceReferenceDate: statement.double(11))
            ))
        }
        return result
    }

    // MARK: - FileHashCacheRepository

    public func records(forPaths paths: [String]) throws -> [String: FileHashRecord] {
        let statement = try connection.statement("SELECT path, file_identifier, size, modified, partial_hash, full_hash FROM file_hash WHERE path = ?1")
        var result: [String: FileHashRecord] = [:]
        for path in paths {
            statement.bind(1, path)
            if try statement.step() {
                result[path] = FileHashRecord(
                    path: path, fileIdentifier: UInt64(bitPattern: statement.int64(1)), size: statement.int64(2),
                    modified: statement.double(3), partialHash: statement.string(4), fullHash: statement.string(5)
                )
            }
            statement.reset()
        }
        return result
    }

    public func store(_ records: [FileHashRecord]) throws {
        guard !records.isEmpty else { return }
        try connection.transaction {
            let statement = try connection.statement("""
            INSERT OR REPLACE INTO file_hash (path, file_identifier, size, modified, partial_hash, full_hash) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            """)
            for record in records {
                statement.bind(1, record.path)
                statement.bind(2, Int64(bitPattern: record.fileIdentifier))
                statement.bind(3, record.size)
                statement.bind(4, record.modified)
                statement.bind(5, record.partialHash)
                statement.bind(6, record.fullHash)
                try statement.run()
            }
        }
    }
}

extension SQLiteStore: SavedDataEraser {
    public func eraseSavedData() async throws {
        try eraseAllData()
    }
}
