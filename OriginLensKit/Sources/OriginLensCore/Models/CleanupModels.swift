import Foundation

/// Suggestion buckets shown on the Suggestions screen.
public enum SuggestionGroup: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case safeCleanup
    case reviewRecommended
    case largeButImportant
    case duplicates
    case developerArtifacts
    case unknownItems

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .safeCleanup: L10n.string("group.safe", "Safe Cleanup")
        case .reviewRecommended: L10n.string("group.review", "Review Recommended")
        case .largeButImportant: L10n.string("group.important", "Large but Important")
        case .duplicates: L10n.string("group.duplicates", "Duplicates")
        case .developerArtifacts: L10n.string("group.developer", "Developer Artifacts")
        case .unknownItems: L10n.string("group.unknown", "Unknown Items")
        }
    }

    public var subtitle: String {
        switch self {
        case .safeCleanup:
            L10n.string("group.safe.subtitle", "Regenerable data such as caches and old logs.")
        case .reviewRecommended:
            L10n.string("group.review.subtitle", "Probably removable, but only you can confirm.")
        case .largeButImportant:
            L10n.string("group.important.subtitle", "Big items that likely matter. Consider archiving instead of removing.")
        case .duplicates:
            L10n.string("group.duplicates.subtitle", "Identical copies of the same file. Keep at least one.")
        case .developerArtifacts:
            L10n.string("group.developer.subtitle", "Build outputs and dependencies that tools can recreate.")
        case .unknownItems:
            L10n.string("group.unknown.subtitle", "Large items OriginLens could not identify.")
        }
    }

    public var symbolName: String {
        switch self {
        case .safeCleanup: "sparkles"
        case .reviewRecommended: "eye"
        case .largeButImportant: "star"
        case .duplicates: "square.on.square"
        case .developerArtifacts: "hammer"
        case .unknownItems: "questionmark.diamond"
        }
    }
}

/// A node OriginLens suggests looking at, with everything needed to explain it.
public struct CleanupCandidate: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public let nodeID: NodeID?
    public let url: URL
    public let name: String
    public let kind: NodeKind
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let classification: ClassificationResult
    public let group: SuggestionGroup
    public let modifiedAt: Date?
    public let accessedAt: Date?
    public let appearsActivelyUsed: Bool
    /// For duplicates: identifier of the duplicate group.
    public let duplicateGroupID: String?

    public init(
        nodeID: NodeID?,
        url: URL,
        name: String,
        kind: NodeKind,
        allocatedBytes: Int64,
        logicalBytes: Int64,
        classification: ClassificationResult,
        group: SuggestionGroup,
        modifiedAt: Date?,
        accessedAt: Date?,
        appearsActivelyUsed: Bool,
        duplicateGroupID: String? = nil
    ) {
        self.id = url.path
        self.nodeID = nodeID
        self.url = url
        self.name = name
        self.kind = kind
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.classification = classification
        self.group = group
        self.modifiedAt = modifiedAt
        self.accessedAt = accessedAt
        self.appearsActivelyUsed = appearsActivelyUsed
        self.duplicateGroupID = duplicateGroupID
    }

    public var safetyLevel: SafetyLevel { classification.safetyLevel }
    public var category: FileCategory { classification.category }
    public var reclaimableBytes: Int64 { allocatedBytes }
}

public enum CleanupOperationState: String, Codable, Sendable, Hashable {
    case running
    case completed
    case completedWithIssues
    case cancelled
    /// The app stopped while the operation was running; see entries for details.
    case interrupted
    case dryRun
}

public enum CleanupEntryStatus: String, Codable, Sendable, Hashable, CaseIterable {
    /// Recorded before the move is attempted (write-ahead).
    case pending
    case movedToTrash
    case skipped
    case failed
    case restored
    /// Dry run: would have been moved.
    case simulated
    /// The move may or may not have happened (app stopped mid-operation). Needs verification.
    case needsVerification

    public var title: String {
        switch self {
        case .pending: L10n.string("entry.pending", "Pending")
        case .movedToTrash: L10n.string("entry.moved", "Moved to Trash")
        case .skipped: L10n.string("entry.skipped", "Skipped")
        case .failed: L10n.string("entry.failed", "Failed")
        case .restored: L10n.string("entry.restored", "Restored")
        case .simulated: L10n.string("entry.simulated", "Would be moved (dry run)")
        case .needsVerification: L10n.string("entry.verify", "Needs verification")
        }
    }
}

/// One cleanup run.
public struct CleanupOperation: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let createdAt: Date
    public var finishedAt: Date?
    public var state: CleanupOperationState
    public var isDryRun: Bool
    public var plannedBytes: Int64
    public var movedBytes: Int64
    public var itemCount: Int

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        finishedAt: Date? = nil,
        state: CleanupOperationState = .running,
        isDryRun: Bool,
        plannedBytes: Int64,
        movedBytes: Int64 = 0,
        itemCount: Int
    ) {
        self.id = id
        self.createdAt = createdAt
        self.finishedAt = finishedAt
        self.state = state
        self.isDryRun = isDryRun
        self.plannedBytes = plannedBytes
        self.movedBytes = movedBytes
        self.itemCount = itemCount
    }
}

/// Journal record for one item of a cleanup operation. Written before and after every move.
public struct CleanupJournalEntry: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let operationID: UUID
    public let originalPath: String
    public var trashPath: String?
    public let allocatedBytes: Int64
    public let category: FileCategory
    public let safetyLevel: SafetyLevel
    public let ruleIdentifier: String?
    public let explanation: String
    public var status: CleanupEntryStatus
    public var message: String?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        operationID: UUID,
        originalPath: String,
        trashPath: String? = nil,
        allocatedBytes: Int64,
        category: FileCategory,
        safetyLevel: SafetyLevel,
        ruleIdentifier: String?,
        explanation: String,
        status: CleanupEntryStatus,
        message: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.operationID = operationID
        self.originalPath = originalPath
        self.trashPath = trashPath
        self.allocatedBytes = allocatedBytes
        self.category = category
        self.safetyLevel = safetyLevel
        self.ruleIdentifier = ruleIdentifier
        self.explanation = explanation
        self.status = status
        self.message = message
        self.updatedAt = updatedAt
    }

    public var name: String { (originalPath as NSString).lastPathComponent }
    public var canBeRestored: Bool { status == .movedToTrash && trashPath != nil }
}
