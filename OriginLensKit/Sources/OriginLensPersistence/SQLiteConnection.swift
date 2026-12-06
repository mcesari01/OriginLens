import Foundation
import OriginLensCore
import SQLite3

public enum SQLiteError: Error, LocalizedError, Equatable {
    case openFailed(String)
    case statementFailed(String)
    case migrationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let message):
            L10n.format("db.open", "The local scan database could not be opened (%@).", message)
        case .statementFailed(let message):
            L10n.format("db.statement", "The local scan database reported an error (%@).", message)
        case .migrationFailed(let message):
            L10n.format("db.migration", "The local scan database could not be upgraded (%@).", message)
        }
    }
}

private let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Minimal wrapper around the SQLite C API. Not thread-safe; owned by `SQLiteStore` (an actor).
final class SQLiteConnection {
    private(set) var handle: OpaquePointer?
    private var statementCache: [String: OpaquePointer] = [:]

    init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let db { sqlite3_close(db) }
            throw SQLiteError.openFailed(message)
        }
        handle = db
        sqlite3_busy_timeout(db, 5_000)
    }

    deinit {
        for statement in statementCache.values {
            sqlite3_finalize(statement)
        }
        if let handle { sqlite3_close(handle) }
    }

    var errorMessage: String {
        handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed"
    }

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? errorMessage
            sqlite3_free(error)
            throw SQLiteError.statementFailed(message)
        }
    }

    /// Runs `body` inside a transaction; rolls back if it throws.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func statement(_ sql: String) throws -> Statement {
        if let cached = statementCache[sql] {
            sqlite3_reset(cached)
            sqlite3_clear_bindings(cached)
            return Statement(handle: cached, connection: self)
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteError.statementFailed(errorMessage)
        }
        statementCache[sql] = statement
        return Statement(handle: statement, connection: self)
    }

    struct Statement {
        let handle: OpaquePointer
        unowned let connection: SQLiteConnection

        func bind(_ index: Int32, _ value: String?) {
            if let value {
                sqlite3_bind_text(handle, index, value, -1, transientDestructor)
            } else {
                sqlite3_bind_null(handle, index)
            }
        }

        func bind(_ index: Int32, _ value: Int64) {
            sqlite3_bind_int64(handle, index, value)
        }

        func bind(_ index: Int32, _ value: Int) {
            sqlite3_bind_int64(handle, index, Int64(value))
        }

        func bind(_ index: Int32, _ value: Double) {
            sqlite3_bind_double(handle, index, value)
        }

        func bind(_ index: Int32, _ value: Double?) {
            if let value { sqlite3_bind_double(handle, index, value) } else { sqlite3_bind_null(handle, index) }
        }

        func bind(_ index: Int32, _ value: Data?) {
            guard let value else {
                sqlite3_bind_null(handle, index)
                return
            }
            value.withUnsafeBytes { bytes in
                _ = sqlite3_bind_blob(handle, index, bytes.baseAddress, Int32(bytes.count), transientDestructor)
            }
        }

        /// Steps once. Returns `true` when a row is available.
        @discardableResult
        func step() throws -> Bool {
            switch sqlite3_step(handle) {
            case SQLITE_ROW: return true
            case SQLITE_DONE: return false
            default: throw SQLiteError.statementFailed(connection.errorMessage)
            }
        }

        func run() throws {
            defer { sqlite3_reset(handle) }
            _ = try step()
        }

        func reset() {
            sqlite3_reset(handle)
            sqlite3_clear_bindings(handle)
        }

        func string(_ column: Int32) -> String? {
            guard sqlite3_column_type(handle, column) != SQLITE_NULL, let text = sqlite3_column_text(handle, column) else { return nil }
            return String(cString: text)
        }

        func int64(_ column: Int32) -> Int64 {
            sqlite3_column_int64(handle, column)
        }

        func double(_ column: Int32) -> Double {
            sqlite3_column_double(handle, column)
        }

        func optionalDouble(_ column: Int32) -> Double? {
            sqlite3_column_type(handle, column) == SQLITE_NULL ? nil : sqlite3_column_double(handle, column)
        }

        func data(_ column: Int32) -> Data? {
            guard sqlite3_column_type(handle, column) != SQLITE_NULL, let bytes = sqlite3_column_blob(handle, column) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(handle, column)))
        }
    }
}
