import Foundation

/// Immutable value snapshot of one node in a scan tree.
public struct FileNode: Identifiable, Codable, Sendable, Hashable {
    public let id: FileIdentifier
    public let parentID: FileIdentifier?
    public let url: URL
    public let name: String
    public let kind: NodeKind
    public let flags: NodeFlags
    /// Logical size in bytes (subtree total for containers).
    public let byteSize: Int64
    /// Allocated size on disk in bytes (subtree total for containers).
    public let allocatedByteSize: Int64?
    /// Number of direct entries (retained nodes plus grouped small files).
    public let childCount: Int
    /// Number of files in the subtree.
    public let fileCount: Int
    public let modifiedAt: Date?
    /// Newest modification date found anywhere in the subtree.
    public let newestModifiedAt: Date?
    public let accessedAt: Date?
    public let createdAt: Date?
    public let category: FileCategory?
    public let compactClassification: CompactClassification
    /// Full explained classification, only populated when explicitly requested.
    public var classification: ClassificationResult?
    public let isProtected: Bool
    public let scanState: ScanState
    public let depth: Int

    public init(
        id: FileIdentifier,
        parentID: FileIdentifier?,
        url: URL,
        name: String,
        kind: NodeKind,
        flags: NodeFlags,
        byteSize: Int64,
        allocatedByteSize: Int64?,
        childCount: Int,
        fileCount: Int,
        modifiedAt: Date?,
        newestModifiedAt: Date?,
        accessedAt: Date?,
        createdAt: Date?,
        category: FileCategory?,
        compactClassification: CompactClassification,
        classification: ClassificationResult? = nil,
        isProtected: Bool,
        scanState: ScanState,
        depth: Int
    ) {
        self.id = id
        self.parentID = parentID
        self.url = url
        self.name = name
        self.kind = kind
        self.flags = flags
        self.byteSize = byteSize
        self.allocatedByteSize = allocatedByteSize
        self.childCount = childCount
        self.fileCount = fileCount
        self.modifiedAt = modifiedAt
        self.newestModifiedAt = newestModifiedAt
        self.accessedAt = accessedAt
        self.createdAt = createdAt
        self.category = category
        self.compactClassification = compactClassification
        self.classification = classification
        self.isProtected = isProtected
        self.scanState = scanState
        self.depth = depth
    }

    public var path: String { url.path }
    public var safetyLevel: SafetyLevel { classification?.safetyLevel ?? compactClassification.safety }
    public var isContainer: Bool { kind.isContainer }
    public var isSmallItemsGroup: Bool { kind == .smallItems }

    public func size(for mode: SizeMode) -> Int64 {
        switch mode {
        case .allocated: allocatedByteSize ?? byteSize
        case .logical: byteSize
        }
    }

    /// Whether a user may add this node to a cleanup review.
    public var canBeReviewedForCleanup: Bool {
        !isSmallItemsGroup && depth > 0 && safetyLevel.canBeReviewedForCleanup && !flags.contains(.removed)
    }
}
