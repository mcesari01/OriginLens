import Darwin
import Foundation
import OriginLensCore

/// Current on-disk facts about a path, read without following symbolic links.
public struct FileSystemFacts: Sendable, Hashable {
    public var exists: Bool
    /// `false` when the item may exist but its details could not be read (for example permission denied).
    public var isAccessible: Bool
    public var fileIdentifier: UInt64?
    public var isSymbolicLink: Bool
    public var isDirectory: Bool
    public var isLocked: Bool

    public init(
        exists: Bool,
        isAccessible: Bool = true,
        fileIdentifier: UInt64? = nil,
        isSymbolicLink: Bool = false,
        isDirectory: Bool = false,
        isLocked: Bool = false
    ) {
        self.exists = exists
        self.isAccessible = isAccessible
        self.fileIdentifier = fileIdentifier
        self.isSymbolicLink = isSymbolicLink
        self.isDirectory = isDirectory
        self.isLocked = isLocked
    }

    public static let missing = FileSystemFacts(exists: false)
    public static let inaccessible = FileSystemFacts(exists: true, isAccessible: false)
}

public protocol CleanupFileSystem: Sendable {
    func facts(atPath path: String) -> FileSystemFacts
}

public struct LiveCleanupFileSystem: CleanupFileSystem {
    public init() {}

    public func facts(atPath path: String) -> FileSystemFacts {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            let code = errno
            return code == ENOENT || code == ENOTDIR ? .missing : .inaccessible
        }
        let type = info.st_mode & S_IFMT
        return FileSystemFacts(
            exists: true,
            fileIdentifier: UInt64(info.st_ino),
            isSymbolicLink: type == S_IFLNK,
            isDirectory: type == S_IFDIR,
            isLocked: info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) != 0
        )
    }
}

/// A candidate the user selected for cleanup, with the facts recorded at scan time.
public struct CleanupRequestItem: Sendable, Hashable, Identifiable {
    public let candidate: CleanupCandidate
    /// Inode observed during the scan; used to detect items replaced since.
    public let expectedFileIdentifier: UInt64?
    /// Root of the scan the candidate came from.
    public let scanRootPath: String
    /// Set for copies selected from a duplicate group.
    public let duplicateGroupID: String?
    /// Number of physical copies in that duplicate group.
    public let duplicateCopyCount: Int?

    public init(
        candidate: CleanupCandidate,
        expectedFileIdentifier: UInt64?,
        scanRootPath: String,
        duplicateGroupID: String? = nil,
        duplicateCopyCount: Int? = nil
    ) {
        self.candidate = candidate
        self.expectedFileIdentifier = expectedFileIdentifier
        self.scanRootPath = PathUtilities.standardized(scanRootPath)
        self.duplicateGroupID = duplicateGroupID ?? candidate.duplicateGroupID
        self.duplicateCopyCount = duplicateCopyCount
    }

    public var id: String { candidate.id }
    public var path: String { PathUtilities.standardized(candidate.url.path) }
}

public enum CleanupSkipReason: Sendable, Hashable {
    case protectedLocation(String)
    case protectedClassification
    case highRiskNotConfirmed
    case notFound
    case changedSinceScan
    case outsideScanScope
    case symbolicLinkInPath
    case alreadyInTrash
    case coveredBySelectedFolder(String)
    case lastCopyOfDuplicate
    case scanRoot
    case notAnItem
    case locked
    case notAccessible

    public var explanation: String {
        switch self {
        case .protectedLocation(let detail):
            detail
        case .protectedClassification:
            L10n.string("skip.protected", "This item is protected. OriginLens will not move it.")
        case .highRiskNotConfirmed:
            L10n.string("skip.highRisk", "High-risk item. Confirm it individually in the review before it can be moved.")
        case .notFound:
            L10n.string("skip.notFound", "The item no longer exists at this location. It may have been moved or removed already.")
        case .changedSinceScan:
            L10n.string("skip.changed", "The item was replaced or changed since the scan. Rescan before cleaning it up.")
        case .outsideScanScope:
            L10n.string("skip.scope", "The item is outside the folder that was scanned.")
        case .symbolicLinkInPath:
            L10n.string("skip.symlink", "A folder on the way to this item is now a symbolic link, so OriginLens cannot be sure what would be moved.")
        case .alreadyInTrash:
            L10n.string("skip.trash", "The item is already in the Trash.")
        case .coveredBySelectedFolder(let folder):
            L10n.format("skip.covered", "Included in the selected folder “%@”.", folder)
        case .lastCopyOfDuplicate:
            L10n.string("skip.lastCopy", "Every copy of this duplicate was selected. OriginLens keeps one copy so the file is not lost.")
        case .scanRoot:
            L10n.string("skip.root", "The scanned folder itself cannot be moved to the Trash.")
        case .notAnItem:
            L10n.string("skip.notItem", "This entry groups many small files and is not a single item that can be moved.")
        case .locked:
            L10n.string("skip.locked", "The item is locked (Finder › Get Info › Locked). Unlock it first if you really want to remove it.")
        case .notAccessible:
            L10n.string("skip.notAccessible", "OriginLens cannot read this item's details (permission denied), so it cannot confirm it is the same item that was scanned.")
        }
    }

    public var isInformational: Bool {
        if case .coveredBySelectedFolder = self { return true }
        return false
    }
}

public struct PlannedCleanupItem: Sendable, Hashable, Identifiable {
    public let request: CleanupRequestItem
    public let warnings: [String]

    public var id: String { request.id }
    public var candidate: CleanupCandidate { request.candidate }
}

public struct SkippedCleanupItem: Sendable, Hashable, Identifiable {
    public let request: CleanupRequestItem
    public let reason: CleanupSkipReason

    public var id: String { request.id }
    public var candidate: CleanupCandidate { request.candidate }
}

/// The dry-run result: exactly what would be moved and what would be skipped, and why.
public struct CleanupPlan: Sendable, Hashable {
    public let items: [PlannedCleanupItem]
    public let skipped: [SkippedCleanupItem]

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.candidate.allocatedBytes } }

    public var countsBySafety: [SafetyLevel: Int] {
        items.reduce(into: [:]) { $0[$1.candidate.safetyLevel, default: 0] += 1 }
    }

    public var activeItemCount: Int { items.filter { $0.candidate.appearsActivelyUsed }.count }
    public var isEmpty: Bool { items.isEmpty }
}

/// Validates cleanup selections. Every check runs again right before each item is moved.
public struct CleanupPlanner: Sendable {
    public let policy: ProtectedPathPolicy
    public let fileSystem: any CleanupFileSystem
    public let trashLocations: [String]

    public init(policy: ProtectedPathPolicy, fileSystem: any CleanupFileSystem = LiveCleanupFileSystem(), trashLocations: [String]? = nil) {
        self.policy = policy
        self.fileSystem = fileSystem
        self.trashLocations = (trashLocations ?? [PathUtilities.appending(".Trash", to: policy.homePath), "/.Trashes"])
            .map(PathUtilities.standardized)
    }

    /// `duplicateGroups` are the groups of the latest duplicate analysis: a copy belongs to its group however it was
    /// added to the review — from the duplicates, the Explorer or the suggestions — so one copy is always kept.
    public func plan(
        _ requests: [CleanupRequestItem],
        confirmedHighRiskIDs: Set<String> = [],
        duplicateGroups: [DuplicateGroup] = []
    ) -> CleanupPlan {
        let requests = Self.assigningDuplicateGroups(requests, from: duplicateGroups)
        var items: [PlannedCleanupItem] = []
        var skipped: [SkippedCleanupItem] = []

        // Shorter paths first so parents are accepted before their children.
        let ordered = requests.sorted { $0.path.count != $1.path.count ? $0.path.count < $1.path.count : $0.path < $1.path }
        var acceptedPaths: [String] = []

        for request in ordered {
            if let parent = acceptedPaths.first(where: { PathUtilities.isPath(request.path, strictlyInside: $0) }) {
                skipped.append(SkippedCleanupItem(request: request, reason: .coveredBySelectedFolder((parent as NSString).lastPathComponent)))
                continue
            }
            if let reason = validate(request, confirmedHighRisk: confirmedHighRiskIDs.contains(request.id)) {
                skipped.append(SkippedCleanupItem(request: request, reason: reason))
                continue
            }
            items.append(PlannedCleanupItem(request: request, warnings: warnings(for: request.candidate)))
            acceptedPaths.append(request.path)
        }

        // Never plan to remove every copy of a duplicate: if all copies are selected — on their own, or inside a
        // selected folder — keep one of those selected on their own.
        let copiesByGroup = Dictionary(duplicateGroups.map { ($0.id, $0.copies.map { PathUtilities.standardized($0.url.path) }) }) { first, _ in first }
        let plannedDuplicates = Dictionary(grouping: items.filter { $0.request.duplicateGroupID != nil }, by: { $0.request.duplicateGroupID ?? "" })
        var dropped = Set<String>()
        for (groupID, planned) in plannedDuplicates {
            guard let first = planned.first, let totalCopies = first.request.duplicateCopyCount else { continue }
            let plannedPaths = Set(planned.map(\.request.path))
            let insideSelectedFolders = (copiesByGroup[groupID] ?? []).filter { copy in
                !plannedPaths.contains(copy) && acceptedPaths.contains { PathUtilities.isPath(copy, strictlyInside: $0) }
            }
            guard planned.count + insideSelectedFolders.count >= totalCopies else { continue }
            // Keep the oldest copy (most likely the original).
            let keep = planned.min { ($0.candidate.modifiedAt ?? .distantFuture) < ($1.candidate.modifiedAt ?? .distantFuture) } ?? first
            dropped.insert(keep.id)
            skipped.append(SkippedCleanupItem(request: keep.request, reason: .lastCopyOfDuplicate))
        }
        items.removeAll { dropped.contains($0.id) }
        return CleanupPlan(items: items.sorted { $0.candidate.allocatedBytes > $1.candidate.allocatedBytes }, skipped: skipped)
    }

    /// Gives each request that is a copy found by the duplicate analysis its group, if it came without one.
    static func assigningDuplicateGroups(_ requests: [CleanupRequestItem], from groups: [DuplicateGroup]) -> [CleanupRequestItem] {
        guard !groups.isEmpty else { return requests }
        var groupByPath: [String: DuplicateGroup] = [:]
        for group in groups {
            for copy in group.copies {
                groupByPath[PathUtilities.standardized(copy.url.path)] = group
            }
        }
        return requests.map { request in
            guard request.duplicateGroupID == nil || request.duplicateCopyCount == nil, let group = groupByPath[request.path] else {
                return request
            }
            return CleanupRequestItem(
                candidate: request.candidate, expectedFileIdentifier: request.expectedFileIdentifier,
                scanRootPath: request.scanRootPath, duplicateGroupID: group.id, duplicateCopyCount: group.physicalCopyCount
            )
        }
    }

    /// Returns why a request must not be moved, or `nil` if it may be moved.
    public func validate(_ request: CleanupRequestItem, confirmedHighRisk: Bool) -> CleanupSkipReason? {
        let candidate = request.candidate
        let path = request.path
        if candidate.kind == .smallItems { return .notAnItem }
        if path == request.scanRootPath || path == "/" { return .scanRoot }
        if let verdict = policy.evaluate(path: path), verdict.isHardProtected {
            return .protectedLocation(verdict.explanation)
        }
        if candidate.safetyLevel == .protected || candidate.classification.recommendedAction == .protected {
            return .protectedClassification
        }
        if let verdict = policy.evaluate(path: path), verdict.floor == .highRisk, !confirmedHighRisk {
            return .highRiskNotConfirmed
        }
        if candidate.safetyLevel == .highRisk && !confirmedHighRisk {
            return .highRiskNotConfirmed
        }
        if trashLocations.contains(where: { PathUtilities.isPath(path, inside: $0) }) || path.lowercased().contains("/.trashes/") {
            return .alreadyInTrash
        }
        guard PathUtilities.isPath(path, strictlyInside: request.scanRootPath) else { return .outsideScanScope }

        // Every folder between the scan root and the item must still be a real folder.
        if let components = PathUtilities.relativeComponents(of: path, to: request.scanRootPath) {
            var current = request.scanRootPath
            for component in components.dropLast() {
                current = PathUtilities.appending(component, to: current)
                let facts = fileSystem.facts(atPath: current)
                if !facts.exists { return .notFound }
                if !facts.isAccessible { return .notAccessible }
                if facts.isSymbolicLink || !facts.isDirectory { return .symbolicLinkInPath }
            }
        }
        let facts = fileSystem.facts(atPath: path)
        guard facts.exists else { return .notFound }
        guard facts.isAccessible else { return .notAccessible }
        if let expected = request.expectedFileIdentifier, expected != 0, facts.fileIdentifier != expected {
            return .changedSinceScan
        }
        if facts.isLocked { return .locked }
        return nil
    }

    func warnings(for candidate: CleanupCandidate) -> [String] {
        var result: [String] = []
        if candidate.appearsActivelyUsed {
            result.append(L10n.string("warning.active", "Changed recently — it may be in use. Quit the app or tool that uses it first."))
        }
        if candidate.safetyLevel >= .reviewRequired {
            result.append(L10n.format("warning.review", "%@: check that you no longer need it.", candidate.safetyLevel.title))
        }
        if candidate.kind == .symbolicLink {
            result.append(L10n.string("warning.symlink", "Only the link is moved; the item it points to stays where it is."))
        }
        return result
    }
}
