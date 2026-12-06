import Foundation

/// Predefined scan scopes offered in the UI.
public enum ScanScopeKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case home
    case desktop
    case documents
    case downloads
    case library
    case developer
    case applications
    /// The whole startup disk, `/`.
    case startupDisk
    case volume
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: L10n.string("scope.home", "Home Folder")
        case .desktop: L10n.string("scope.desktop", "Desktop")
        case .documents: L10n.string("scope.documents", "Documents")
        case .downloads: L10n.string("scope.downloads", "Downloads")
        case .library: L10n.string("scope.library", "Library")
        case .developer: L10n.string("scope.developer", "Developer")
        case .applications: L10n.string("scope.applications", "Applications")
        case .startupDisk: Self.startupDiskName
        case .volume: L10n.string("scope.volume", "Volume")
        case .custom: L10n.string("scope.custom", "Folder")
        }
    }

    public var symbolName: String {
        switch self {
        case .home: "house"
        case .desktop: "menubar.dock.rectangle"
        case .documents: "doc"
        case .downloads: "arrow.down.circle"
        case .library: "books.vertical"
        case .developer: "hammer"
        case .applications: "square.grid.2x2"
        case .startupDisk: "internaldrive"
        case .volume: "externaldrive"
        case .custom: "folder"
        }
    }

    /// Default location for the scope, relative to the given home directory.
    public func defaultURL(homeDirectory: URL) -> URL? {
        switch self {
        case .home: homeDirectory
        case .desktop: homeDirectory.appendingPathComponent("Desktop", isDirectory: true)
        case .documents: homeDirectory.appendingPathComponent("Documents", isDirectory: true)
        case .downloads: homeDirectory.appendingPathComponent("Downloads", isDirectory: true)
        case .library: homeDirectory.appendingPathComponent("Library", isDirectory: true)
        case .developer: homeDirectory.appendingPathComponent("Library/Developer", isDirectory: true)
        case .applications: URL(fileURLWithPath: "/Applications", isDirectory: true)
        case .startupDisk: URL(fileURLWithPath: "/", isDirectory: true)
        case .volume, .custom: nil
        }
    }

    /// The name the startup disk has in Finder, usually “Macintosh HD”.
    public static let startupDiskName: String = {
        let values = try? URL(fileURLWithPath: "/", isDirectory: true).resourceValues(forKeys: [.volumeLocalizedNameKey])
        return values?.volumeLocalizedName ?? L10n.string("scope.startupDisk", "Macintosh HD")
    }()
}

/// What to scan and how.
public struct ScanScope: Codable, Sendable, Hashable, Identifiable {
    public var kind: ScanScopeKind
    public var rootURL: URL
    public var displayName: String
    /// Descend into other volumes mounted below the root. Off by default.
    public var crossesVolumes: Bool
    /// Scan other apps' sandbox containers. macOS asks for permission, so this is opt-in.
    public var includesAppContainers: Bool
    /// Absolute paths the user excluded from scanning.
    public var exclusions: [String]
    /// Files smaller than this are grouped per folder instead of being tracked individually.
    public var retentionThreshold: Int64

    public init(
        kind: ScanScopeKind,
        rootURL: URL,
        displayName: String? = nil,
        crossesVolumes: Bool = false,
        includesAppContainers: Bool = false,
        exclusions: [String] = [],
        retentionThreshold: Int64 = ScanScope.defaultRetentionThreshold
    ) {
        self.kind = kind
        self.rootURL = rootURL.standardizedFileURL
        self.displayName = displayName ?? (kind == .custom || kind == .volume ? rootURL.lastPathComponent : kind.title)
        self.crossesVolumes = crossesVolumes
        self.includesAppContainers = includesAppContainers
        self.exclusions = exclusions
        self.retentionThreshold = retentionThreshold
    }

    public static let defaultRetentionThreshold: Int64 = 256 * 1024

    public var id: String { rootURL.path }
    public var rootPath: String { PathUtilities.standardized(rootURL.path) }
}

public enum ScanSessionState: String, Codable, Sendable, Hashable {
    case inProgress
    case completed
    case cancelled
    /// The app quit or crashed while scanning; results are partial.
    case interrupted
    case failed

    public var isPartial: Bool { self != .completed }

    public var title: String {
        switch self {
        case .inProgress: L10n.string("session.inProgress", "In progress")
        case .completed: L10n.string("session.completed", "Completed")
        case .cancelled: L10n.string("session.cancelled", "Cancelled (partial results)")
        case .interrupted: L10n.string("session.interrupted", "Interrupted (partial results)")
        case .failed: L10n.string("session.failed", "Failed")
        }
    }
}

/// Totals for a scan, cheap to persist and display without loading nodes.
public struct ScanSummary: Codable, Sendable, Hashable {
    public var logicalBytes: Int64
    public var allocatedBytes: Int64
    public var fileCount: Int
    public var directoryCount: Int
    public var retainedNodeCount: Int
    /// Problems that may make results incomplete (informational notes excluded).
    public var issueCount: Int
    /// Count of every recorded issue by `ScanIssue.Kind` raw value, including informational notes.
    public var issueCounts: [String: Int]
    public var categories: [CategoryAggregate]

    public init(
        logicalBytes: Int64 = 0,
        allocatedBytes: Int64 = 0,
        fileCount: Int = 0,
        directoryCount: Int = 0,
        retainedNodeCount: Int = 0,
        issueCount: Int = 0,
        issueCounts: [String: Int] = [:],
        categories: [CategoryAggregate] = []
    ) {
        self.logicalBytes = logicalBytes
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.directoryCount = directoryCount
        self.retainedNodeCount = retainedNodeCount
        self.issueCount = issueCount
        self.issueCounts = issueCounts
        self.categories = categories
    }
}

public struct ScanSession: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public var scope: ScanScope
    public var startedAt: Date
    public var finishedAt: Date?
    public var state: ScanSessionState
    public var summary: ScanSummary
    public var ruleCatalogVersion: Int
    public var volume: VolumeInfo?

    public init(
        id: UUID = UUID(),
        scope: ScanScope,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        state: ScanSessionState = .inProgress,
        summary: ScanSummary = ScanSummary(),
        ruleCatalogVersion: Int,
        volume: VolumeInfo? = nil
    ) {
        self.id = id
        self.scope = scope
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.state = state
        self.summary = summary
        self.ruleCatalogVersion = ruleCatalogVersion
        self.volume = volume
    }

    public var duration: TimeInterval? {
        finishedAt.map { $0.timeIntervalSince(startedAt) }
    }
}

public struct VolumeInfo: Codable, Sendable, Hashable {
    public var name: String
    public var mountPath: String
    public var totalCapacity: Int64?
    public var availableCapacity: Int64?
    public var availableForImportantUsage: Int64?
    public var isInternal: Bool?
    public var supportsTrash: Bool?
    public var fileSystemName: String?

    public init(
        name: String,
        mountPath: String,
        totalCapacity: Int64? = nil,
        availableCapacity: Int64? = nil,
        availableForImportantUsage: Int64? = nil,
        isInternal: Bool? = nil,
        supportsTrash: Bool? = nil,
        fileSystemName: String? = nil
    ) {
        self.name = name
        self.mountPath = mountPath
        self.totalCapacity = totalCapacity
        self.availableCapacity = availableCapacity
        self.availableForImportantUsage = availableForImportantUsage
        self.isInternal = isInternal
        self.supportsTrash = supportsTrash
        self.fileSystemName = fileSystemName
    }

    public var usedCapacity: Int64? {
        guard let total = totalCapacity, let available = availableForImportantUsage ?? availableCapacity else { return nil }
        return max(0, total - available)
    }
}

/// A problem encountered while scanning. Issues are aggregated, never silently dropped.
public struct ScanIssue: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case permissionDenied
        case privacyProtected
        case notFound
        case ioError
        case mountPointSkipped
        /// The startup disk's Data volume seen through its own mount point, already measured through the
        /// firmlinks at the top of the disk.
        case alreadyCounted
        case symbolicLinkNotFollowed
        case excluded
        case appContainersSkipped
        /// A cloud folder (iCloud Drive, OneDrive, Dropbox…) whose contents are not on this Mac.
        case onlineOnly
        case pathTooLong

        public var title: String {
            switch self {
            case .permissionDenied: L10n.string("issue.permissionDenied", "Permission denied")
            case .privacyProtected: L10n.string("issue.privacyProtected", "Protected by macOS privacy controls")
            case .notFound: L10n.string("issue.notFound", "Disappeared during scan")
            case .ioError: L10n.string("issue.ioError", "Read error")
            case .mountPointSkipped: L10n.string("issue.mountPoint", "Other volume not scanned")
            case .alreadyCounted: L10n.string("issue.alreadyCounted", "Already counted")
            case .symbolicLinkNotFollowed: L10n.string("issue.symlink", "Symbolic link not followed")
            case .excluded: L10n.string("issue.excluded", "Excluded by you")
            case .appContainersSkipped: L10n.string("issue.containers", "Other apps' data skipped")
            case .onlineOnly: L10n.string("issue.onlineOnly", "Online-only cloud folder")
            case .pathTooLong: L10n.string("issue.pathTooLong", "Path too long")
            }
        }

        public var explanation: String {
            switch self {
            case .permissionDenied:
                L10n.string("issue.permissionDenied.explanation", "The file system refused access. Sizes shown for the parent folders may be lower than the real usage.")
            case .privacyProtected:
                L10n.string("issue.privacyProtected.explanation", "macOS protects this location. Mail, Messages, Safari and similar folders open once Full Disk Access is on; the rest are kept by macOS for its own services and stay closed to every app. Nothing is changed.")
            case .notFound:
                L10n.string("issue.notFound.explanation", "The item was removed or renamed while the scan was running.")
            case .ioError:
                L10n.string("issue.ioError.explanation", "The item could not be read. The disk may be busy, disconnected or damaged.")
            case .mountPointSkipped:
                L10n.string("issue.mountPoint.explanation", "Another volume is mounted here: an external disk, a disk image or a volume macOS keeps for itself. It is not included; scan it separately if you need its size.")
            case .alreadyCounted:
                L10n.string("issue.alreadyCounted.explanation", "This is where macOS keeps the startup disk's data. Its folders — Users, Applications, Library and the others — were measured where they appear at the top of the disk, so they are not counted twice.")
            case .symbolicLinkNotFollowed:
                L10n.string("issue.symlink.explanation", "Symbolic links are never followed, so a scan cannot leave the location you selected.")
            case .excluded:
                L10n.string("issue.excluded.explanation", "You excluded this location from scans. Change this in Settings › Scanning.")
            case .onlineOnly:
                L10n.string("issue.onlineOnly.explanation", "Only this folder's name is on this Mac; its contents stay with the cloud service until you open it. OriginLens does not open it, because that would make the service download the list of what it holds. It takes almost no space here.")
            case .appContainersSkipped:
                L10n.string("issue.containers.explanation", "Other apps' sandbox containers are skipped by default because macOS asks for permission to read them. Enable them in Settings › Scanning.")
            case .pathTooLong:
                L10n.string("issue.pathTooLong.explanation", "The path exceeds the system limit and could not be read.")
            }
        }

        /// Informational issues are expected and are not counted as failures.
        public var isInformational: Bool {
            switch self {
            case .mountPointSkipped, .alreadyCounted, .symbolicLinkNotFollowed, .excluded, .appContainersSkipped, .onlineOnly: true
            default: false
            }
        }
    }

    public let id: UUID
    public let kind: Kind
    public let path: String
    public let detail: String?

    public init(id: UUID = UUID(), kind: Kind, path: String, detail: String? = nil) {
        self.id = id
        self.kind = kind
        self.path = path
        self.detail = detail
    }
}

/// Live progress of a running scan.
public struct ScanProgress: Sendable, Hashable {
    public var filesDiscovered: Int
    public var directoriesDiscovered: Int
    public var directoriesPending: Int
    public var logicalBytes: Int64
    public var allocatedBytes: Int64
    public var currentPath: String
    public var issueCount: Int
    public var elapsed: TimeInterval
    /// 0...1 when an estimate is available (e.g. from a previous scan of the same scope).
    public var estimatedFraction: Double?
    public var topCategories: [CategoryAggregate]

    public init(
        filesDiscovered: Int = 0,
        directoriesDiscovered: Int = 0,
        directoriesPending: Int = 0,
        logicalBytes: Int64 = 0,
        allocatedBytes: Int64 = 0,
        currentPath: String = "",
        issueCount: Int = 0,
        elapsed: TimeInterval = 0,
        estimatedFraction: Double? = nil,
        topCategories: [CategoryAggregate] = []
    ) {
        self.filesDiscovered = filesDiscovered
        self.directoriesDiscovered = directoriesDiscovered
        self.directoriesPending = directoriesPending
        self.logicalBytes = logicalBytes
        self.allocatedBytes = allocatedBytes
        self.currentPath = currentPath
        self.issueCount = issueCount
        self.elapsed = elapsed
        self.estimatedFraction = estimatedFraction
        self.topCategories = topCategories
    }
}
