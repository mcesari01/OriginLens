import Foundation

/// Deletes OriginLens's own saved records: scan results, the cleanup journal and cached file fingerprints.
///
/// Settings › Privacy › Delete Scan History and Cached Data uses it. It never deletes or moves the user's files.
/// Without the journal, though, OriginLens can no longer put back items from earlier cleanups, and the interface
/// says so before anything is erased. Failures are thrown, never swallowed, so nobody is told the data is gone
/// when it is not.
public protocol SavedDataEraser: Sendable {
    func eraseSavedData() async throws
}

/// Erases the in-memory stores used when the database cannot be opened, and in the UI-test mode.
public struct InMemorySavedDataEraser: SavedDataEraser {
    private let scans: InMemoryScanSessionRepository
    private let journal: InMemoryCleanupJournalRepository
    private let hashes: InMemoryFileHashCache

    public init(scans: InMemoryScanSessionRepository, journal: InMemoryCleanupJournalRepository, hashes: InMemoryFileHashCache) {
        self.scans = scans
        self.journal = journal
        self.hashes = hashes
    }

    public func eraseSavedData() async throws {
        await scans.removeAll()
        await journal.removeAll()
        await hashes.removeAll()
    }
}
