import CryptoKit
import Darwin
import Foundation
import OriginLensClassification
import OriginLensCore

/// A file considered for duplicate analysis.
public struct DuplicateCandidateFile: Sendable, Hashable {
    public var path: String
    public var nodeID: NodeID?
    public var logicalSize: Int64
    public var allocatedSize: Int64
    public var modified: Double
    public var created: Double
    public var fileIdentifier: UInt64
    public var isInSensitiveLocation: Bool

    public init(
        path: String,
        nodeID: NodeID? = nil,
        logicalSize: Int64,
        allocatedSize: Int64,
        modified: Double,
        created: Double = 0,
        fileIdentifier: UInt64,
        isInSensitiveLocation: Bool = false
    ) {
        self.path = path
        self.nodeID = nodeID
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.modified = modified
        self.created = created
        self.fileIdentifier = fileIdentifier
        self.isInSensitiveLocation = isInSensitiveLocation
    }
}

public enum DuplicateDetectionError: Error, LocalizedError {
    case cancelled

    public var errorDescription: String? {
        L10n.string("duplicates.cancelled", "Duplicate analysis was cancelled.")
    }
}

/// Opt-in duplicate analysis (stage 2). Reads file contents locally to compute SHA-256 hashes.
///
/// Stages: group by size → collapse hard links → partial hash (first and last 64 KB) → full hash.
/// Files that are not stored locally (iCloud "dataless" files) are skipped because reading them would
/// download them. Nothing is ever removed automatically.
public final class DuplicateDetector: Sendable {
    public let hashCache: any FileHashCacheRepository
    public let options: DuplicateScanOptions

    public init(hashCache: any FileHashCacheRepository, options: DuplicateScanOptions = DuplicateScanOptions()) {
        self.hashCache = hashCache
        self.options = options
    }

    /// Selects retained files from a scan tree. Protected items, Trash contents, links and dataless files are excluded.
    public static func candidateFiles(in tree: ScanTree, catalog: RuleCatalog, options: DuplicateScanOptions) -> [DuplicateCandidateFile] {
        tree.read { reader in
            let count = reader.count
            var sensitiveContainer = [Bool](repeating: false, count: count)
            var files: [DuplicateCandidateFile] = []
            for index in 0..<count {
                let id = NodeID(index)
                let flags = reader.flags(of: id)
                let compact = reader.classification(of: id)
                let rule = catalog.rule(at: compact.ruleIndex)
                let parentSensitive = reader.parent(of: id).map { sensitiveContainer[$0.index] } ?? false
                let sensitiveHere = parentSensitive || flags.contains(.package) || compact.category == .applications
                    || (rule?.packageManaged ?? false) || compact.category == .systemData
                if flags.contains(.directory) {
                    sensitiveContainer[index] = sensitiveHere
                    continue
                }
                guard flags.kind == .file, !flags.contains(.removed), !flags.contains(.dataless) else { continue }
                guard compact.safety != .protected, compact.category != .trash else { continue }
                let size = reader.logicalSize(of: id)
                // Additional hard links report 0 bytes; they are rediscovered through the first link's identity.
                guard size >= options.minimumFileSize else { continue }
                files.append(DuplicateCandidateFile(
                    path: reader.path(of: id), nodeID: id, logicalSize: size, allocatedSize: reader.allocatedSize(of: id),
                    modified: reader.modified(of: id)?.timeIntervalSinceReferenceDate ?? 0,
                    created: reader.created(of: id)?.timeIntervalSinceReferenceDate ?? 0,
                    fileIdentifier: reader.fileIdentifier(of: id), isInSensitiveLocation: sensitiveHere
                ))
            }
            return files
        }
    }

    public func findDuplicates(
        among files: [DuplicateCandidateFile],
        progress: @escaping @Sendable (DuplicateScanProgress) -> Void = { _ in }
    ) async throws -> [DuplicateGroup] {
        progress(DuplicateScanProgress(stage: .groupingBySize, candidatesTotal: files.count))
        let bySize = Dictionary(grouping: files.filter { $0.logicalSize >= options.minimumFileSize }, by: \.logicalSize)
            .filter { $0.value.count > 1 }

        // Hard links are the same data: hash one representative per identity.
        progress(DuplicateScanProgress(stage: .comparingMetadata, candidatesTotal: files.count))
        var representatives: [DuplicateCandidateFile] = []
        var membersByIdentity: [UInt64: [DuplicateCandidateFile]] = [:]
        for (_, group) in bySize {
            let identities = Dictionary(grouping: group, by: \.fileIdentifier)
            guard identities.count > 1 else { continue }
            for (identity, members) in identities {
                membersByIdentity[identity, default: []].append(contentsOf: members)
                if let first = members.first { representatives.append(first) }
            }
        }
        guard !representatives.isEmpty else {
            progress(DuplicateScanProgress(stage: .finished))
            return []
        }

        let cached = (try? await hashCache.records(forPaths: representatives.map(\.path))) ?? [:]
        var newRecords: [String: FileHashRecord] = [:]

        progress(DuplicateScanProgress(stage: .partialHashing, candidatesTotal: representatives.count))
        let partial = try await hashAll(representatives, stage: .partialHashing, cached: cached, progress: progress) { file, record in
            if let record, let value = record.partialHash { return value }
            return try Self.partialHash(of: file, bytes: self.options.partialHashBytes)
        }
        for (file, hash) in partial {
            newRecords[file.path] = FileHashRecord(
                path: file.path, fileIdentifier: file.fileIdentifier, size: file.logicalSize, modified: file.modified,
                partialHash: hash, fullHash: cached[file.path].flatMap { $0.matches(fileIdentifier: file.fileIdentifier, size: file.logicalSize, modified: file.modified) ? $0.fullHash : nil }
            )
        }

        let partialGroups = Dictionary(grouping: partial, by: { "\($0.0.logicalSize)|\($0.1)" }).values.filter { $0.count > 1 }
        let fullCandidates = partialGroups.flatMap { $0.map(\.0) }

        progress(DuplicateScanProgress(stage: .fullHashing, candidatesTotal: fullCandidates.count))
        let full = try await hashAll(fullCandidates, stage: .fullHashing, cached: cached, progress: progress) { file, record in
            if let record, let value = record.fullHash { return value }
            return try Self.fullHash(of: file)
        }
        for (file, hash) in full {
            newRecords[file.path]?.fullHash = hash
        }
        try? await hashCache.store(Array(newRecords.values))

        var groups: [DuplicateGroup] = []
        for (_, entries) in Dictionary(grouping: full, by: { "\($0.0.logicalSize)|\($0.1)" }) where entries.count > 1 {
            let copies = entries.flatMap { membersByIdentity[$0.0.fileIdentifier] ?? [$0.0] }.map { file in
                DuplicateCopy(
                    url: URL(fileURLWithPath: file.path), nodeID: file.nodeID, logicalBytes: file.logicalSize,
                    allocatedBytes: file.allocatedSize, modifiedAt: Date(storedInterval: file.modified),
                    createdAt: Date(storedInterval: file.created), fileIdentifier: file.fileIdentifier,
                    contentIdentifier: Self.contentIdentifier(ofPath: file.path), isInSensitiveLocation: file.isInSensitiveLocation
                )
            }
            let group = DuplicateGroup(contentHash: entries[0].1, fileSize: entries[0].0.logicalSize, copies: copies.sorted { $0.url.path < $1.url.path })
            if group.physicalCopyCount > 1 { groups.append(group) }
        }
        progress(DuplicateScanProgress(stage: .finished, candidatesTotal: files.count, candidatesProcessed: files.count))
        return groups.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    private func hashAll(
        _ files: [DuplicateCandidateFile],
        stage: DuplicateScanProgress.Stage,
        cached: [String: FileHashRecord],
        progress: @escaping @Sendable (DuplicateScanProgress) -> Void,
        compute: @escaping @Sendable (DuplicateCandidateFile, FileHashRecord?) throws -> String
    ) async throws -> [(DuplicateCandidateFile, String)] {
        let limit = max(1, options.maximumConcurrentHashes)
        var results: [(DuplicateCandidateFile, String)] = []
        var processed = 0
        var bytes: Int64 = 0
        try await withThrowingTaskGroup(of: (DuplicateCandidateFile, String?).self) { group in
            var iterator = files.makeIterator()
            var running = 0
            func addNext() -> Bool {
                guard let file = iterator.next() else { return false }
                let record = cached[file.path].flatMap { $0.matches(fileIdentifier: file.fileIdentifier, size: file.logicalSize, modified: file.modified) ? $0 : nil }
                group.addTask {
                    try Task.checkCancellation()
                    // Unreadable or changed files are skipped rather than failing the analysis.
                    return (file, try? compute(file, record))
                }
                return true
            }
            while running < limit, addNext() { running += 1 }
            while let (file, hash) = try await group.next() {
                running -= 1
                processed += 1
                bytes += file.logicalSize
                if let hash { results.append((file, hash)) }
                if processed % 16 == 0 || processed == files.count {
                    progress(DuplicateScanProgress(stage: stage, candidatesTotal: files.count, candidatesProcessed: processed, bytesHashed: bytes))
                }
                if Task.isCancelled { throw DuplicateDetectionError.cancelled }
                if addNext() { running += 1 }
            }
        }
        return results
    }

    // MARK: - Hashing

    enum HashError: Error {
        case unreadable
        case changed
        case notLocal
    }

    static func openVerified(_ file: DuplicateCandidateFile) throws -> Int32 {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw HashError.unreadable }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            close(descriptor)
            throw HashError.unreadable
        }
        guard UInt64(info.st_ino) == file.fileIdentifier, Int64(info.st_size) == file.logicalSize else {
            close(descriptor)
            throw HashError.changed
        }
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else {
            close(descriptor)
            throw HashError.notLocal
        }
        _ = fcntl(descriptor, F_NOCACHE, 1)
        return descriptor
    }

    static func partialHash(of file: DuplicateCandidateFile, bytes: Int) throws -> String {
        let descriptor = try openVerified(file)
        defer { close(descriptor) }
        var hasher = SHA256()
        let chunk = max(1, bytes)
        var buffer = [UInt8](repeating: 0, count: chunk)
        let headCount = pread(descriptor, &buffer, min(chunk, Int(file.logicalSize)), 0)
        guard headCount >= 0 else { throw HashError.unreadable }
        hasher.update(data: buffer.prefix(headCount))
        if file.logicalSize > Int64(chunk * 2) {
            let tailCount = pread(descriptor, &buffer, chunk, off_t(file.logicalSize - Int64(chunk)))
            guard tailCount >= 0 else { throw HashError.unreadable }
            hasher.update(data: buffer.prefix(tailCount))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullHash(of file: DuplicateCandidateFile) throws -> String {
        let descriptor = try openVerified(file)
        defer { close(descriptor) }
        var hasher = SHA256()
        let chunk = 1 << 20
        var buffer = [UInt8](repeating: 0, count: chunk)
        while true {
            if Task.isCancelled { throw CancellationError() }
            let count = read(descriptor, &buffer, chunk)
            if count < 0 {
                if errno == EINTR { continue }
                throw HashError.unreadable
            }
            if count == 0 { break }
            hasher.update(data: buffer.prefix(count))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func contentIdentifier(ofPath path: String) -> UInt64? {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileContentIdentifierKey, .mayShareFileContentKey])
        guard values?.mayShareFileContent == true, let identifier = values?.fileContentIdentifier else { return nil }
        return UInt64(bitPattern: identifier)
    }
}
