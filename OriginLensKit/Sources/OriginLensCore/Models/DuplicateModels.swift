import Foundation

public struct DuplicateCopy: Identifiable, Codable, Sendable, Hashable {
    public let url: URL
    public let nodeID: NodeID?
    public let logicalBytes: Int64
    public let allocatedBytes: Int64
    public let modifiedAt: Date?
    public let createdAt: Date?
    /// File-system identity (inode). Copies with the same identity are hard links to one file.
    public let fileIdentifier: UInt64
    /// APFS content identifier; copies sharing it are clones that share storage.
    public let contentIdentifier: UInt64?
    /// `true` for package-managed or otherwise sensitive locations that need extra care.
    public let isInSensitiveLocation: Bool

    public init(
        url: URL,
        nodeID: NodeID?,
        logicalBytes: Int64,
        allocatedBytes: Int64,
        modifiedAt: Date?,
        createdAt: Date?,
        fileIdentifier: UInt64,
        contentIdentifier: UInt64?,
        isInSensitiveLocation: Bool
    ) {
        self.url = url
        self.nodeID = nodeID
        self.logicalBytes = logicalBytes
        self.allocatedBytes = allocatedBytes
        self.modifiedAt = modifiedAt
        self.createdAt = createdAt
        self.fileIdentifier = fileIdentifier
        self.contentIdentifier = contentIdentifier
        self.isInSensitiveLocation = isInSensitiveLocation
    }

    public var id: String { url.path }
}

public struct DuplicateGroup: Identifiable, Codable, Sendable, Hashable {
    /// Full content hash (hex SHA-256).
    public let id: String
    public let fileSize: Int64
    public let copies: [DuplicateCopy]

    public init(contentHash: String, fileSize: Int64, copies: [DuplicateCopy]) {
        self.id = contentHash
        self.fileSize = fileSize
        self.copies = copies
    }

    public var copyCount: Int { copies.count }

    /// Number of distinct physical copies (hard links and clones share storage).
    public var physicalCopyCount: Int {
        var identities = Set<String>()
        for copy in copies {
            if let content = copy.contentIdentifier {
                identities.insert("c\(content)")
            } else {
                identities.insert("f\(copy.fileIdentifier)")
            }
        }
        return identities.count
    }

    public var totalBytes: Int64 { fileSize * Int64(copyCount) }

    /// Space recoverable by keeping exactly one physical copy.
    public var reclaimableBytes: Int64 { fileSize * Int64(max(0, physicalCopyCount - 1)) }

    public var oldestCopy: DuplicateCopy? {
        copies.min { ($0.modifiedAt ?? .distantFuture) < ($1.modifiedAt ?? .distantFuture) }
    }

    public var newestCopy: DuplicateCopy? {
        copies.max { ($0.modifiedAt ?? .distantPast) < ($1.modifiedAt ?? .distantPast) }
    }

    public var containsHardLinks: Bool {
        Set(copies.map(\.fileIdentifier)).count < copies.count
    }

    public var containsSensitiveLocations: Bool {
        copies.contains(where: \.isInSensitiveLocation)
    }

    public var recommendation: String {
        if physicalCopyCount <= 1 {
            return L10n.string(
                "duplicates.recommendation.shared",
                "These entries share the same storage (hard links or clones). Removing one will not free space."
            )
        }
        if containsSensitiveLocations {
            return L10n.string(
                "duplicates.recommendation.sensitive",
                "Some copies are inside app bundles or package-managed folders. Review manually; tools may expect every copy."
            )
        }
        return L10n.string(
            "duplicates.recommendation.keepOne",
            "Keep one copy (usually the one in the place you expect to find it) and review the others. OriginLens never removes duplicates automatically."
        )
    }
}

/// Settings for the opt-in duplicate analysis.
public struct DuplicateScanOptions: Codable, Sendable, Hashable {
    public var minimumFileSize: Int64
    public var partialHashBytes: Int
    public var maximumConcurrentHashes: Int

    public init(minimumFileSize: Int64 = 1_048_576, partialHashBytes: Int = 64 * 1024, maximumConcurrentHashes: Int = 4) {
        self.minimumFileSize = minimumFileSize
        self.partialHashBytes = partialHashBytes
        self.maximumConcurrentHashes = maximumConcurrentHashes
    }
}

public struct DuplicateScanProgress: Sendable, Hashable {
    public enum Stage: String, Sendable {
        case groupingBySize
        case comparingMetadata
        case partialHashing
        case fullHashing
        case finished
    }

    public var stage: Stage
    public var candidatesTotal: Int
    public var candidatesProcessed: Int
    public var bytesHashed: Int64

    public init(stage: Stage, candidatesTotal: Int = 0, candidatesProcessed: Int = 0, bytesHashed: Int64 = 0) {
        self.stage = stage
        self.candidatesTotal = candidatesTotal
        self.candidatesProcessed = candidatesProcessed
        self.bytesHashed = bytesHashed
    }
}
