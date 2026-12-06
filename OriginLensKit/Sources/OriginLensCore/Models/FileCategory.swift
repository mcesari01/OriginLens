import Foundation

/// Top-level categories. `code` values are persisted and must never be reused or renumbered.
public enum FileCategory: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case applications
    case applicationSupport
    case caches
    case logs
    case temporaryFiles
    case crashReports
    case browserData
    case downloads
    case developerArtifacts
    case buildOutputs
    case packageManagerCaches
    case virtualMachines
    case largeMedia
    case archives
    case documents
    case duplicates
    case oldInstallers
    case systemData
    case userData
    case trash
    case unknown

    public var id: String { rawValue }

    public var code: UInt8 {
        switch self {
        case .unknown: 0
        case .applications: 1
        case .applicationSupport: 2
        case .caches: 3
        case .logs: 4
        case .temporaryFiles: 5
        case .crashReports: 6
        case .browserData: 7
        case .downloads: 8
        case .developerArtifacts: 9
        case .buildOutputs: 10
        case .packageManagerCaches: 11
        case .virtualMachines: 12
        case .largeMedia: 13
        case .archives: 14
        case .documents: 15
        case .duplicates: 16
        case .oldInstallers: 17
        case .systemData: 18
        case .userData: 19
        case .trash: 20
        }
    }

    private static let byCode: [UInt8: FileCategory] = Dictionary(uniqueKeysWithValues: allCases.map { ($0.code, $0) })

    public init(code: UInt8) {
        self = FileCategory.byCode[code] ?? .unknown
    }

    public var title: String {
        switch self {
        case .applications: L10n.string("category.applications", "Applications")
        case .applicationSupport: L10n.string("category.applicationSupport", "Application Support Data")
        case .caches: L10n.string("category.caches", "Caches")
        case .logs: L10n.string("category.logs", "Logs")
        case .temporaryFiles: L10n.string("category.temporaryFiles", "Temporary Files")
        case .crashReports: L10n.string("category.crashReports", "Crash Reports")
        case .browserData: L10n.string("category.browserData", "Browser Data")
        case .downloads: L10n.string("category.downloads", "Downloads")
        case .developerArtifacts: L10n.string("category.developerArtifacts", "Developer Artifacts")
        case .buildOutputs: L10n.string("category.buildOutputs", "Build Outputs")
        case .packageManagerCaches: L10n.string("category.packageManagerCaches", "Package Manager Caches")
        case .virtualMachines: L10n.string("category.virtualMachines", "Virtual Machines & Containers")
        case .largeMedia: L10n.string("category.largeMedia", "Large Media")
        case .archives: L10n.string("category.archives", "Archives")
        case .documents: L10n.string("category.documents", "Documents")
        case .duplicates: L10n.string("category.duplicates", "Duplicates")
        case .oldInstallers: L10n.string("category.oldInstallers", "Old Installers")
        case .systemData: L10n.string("category.systemData", "System Data")
        case .userData: L10n.string("category.userData", "User Data")
        case .trash: L10n.string("category.trash", "Trash")
        case .unknown: L10n.string("category.unknown", "Unknown")
        }
    }

    public var symbolName: String {
        switch self {
        case .applications: "app.dashed"
        case .applicationSupport: "gearshape.2"
        case .caches: "tray.full"
        case .logs: "doc.text.magnifyingglass"
        case .temporaryFiles: "hourglass"
        case .crashReports: "exclamationmark.bubble"
        case .browserData: "globe"
        case .downloads: "arrow.down.circle"
        case .developerArtifacts: "hammer"
        case .buildOutputs: "shippingbox"
        case .packageManagerCaches: "cube.box"
        case .virtualMachines: "server.rack"
        case .largeMedia: "film.stack"
        case .archives: "archivebox"
        case .documents: "doc.richtext"
        case .duplicates: "square.on.square"
        case .oldInstallers: "opticaldiscdrive"
        case .systemData: "gearshape"
        case .userData: "person.crop.square"
        case .trash: "trash"
        case .unknown: "questionmark.folder"
        }
    }

    /// Parent in the category hierarchy, used for grouping and color families.
    public var parent: FileCategory? {
        switch self {
        case .buildOutputs, .packageManagerCaches: .developerArtifacts
        case .crashReports: .logs
        case .oldInstallers: .downloads
        default: nil
        }
    }

    /// The root of this category's family.
    public var family: FileCategory { parent?.family ?? self }

    /// Categories whose members are typically regenerable.
    public var isTypicallyRegenerable: Bool {
        switch self {
        case .caches, .logs, .temporaryFiles, .crashReports, .buildOutputs, .packageManagerCaches, .developerArtifacts:
            true
        default:
            false
        }
    }
}

/// Aggregated size for one category.
public struct CategoryAggregate: Codable, Sendable, Hashable, Identifiable {
    public let category: FileCategory
    public var allocatedBytes: Int64
    public var logicalBytes: Int64
    public var itemCount: Int

    public init(category: FileCategory, allocatedBytes: Int64 = 0, logicalBytes: Int64 = 0, itemCount: Int = 0) {
        self.category = category
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.itemCount = itemCount
    }

    public var id: FileCategory { category }

    public func bytes(for mode: SizeMode) -> Int64 {
        mode == .allocated ? allocatedBytes : logicalBytes
    }
}

/// Which size to present. Allocated ("on disk") is the default because it reflects what cleanup recovers.
public enum SizeMode: String, Codable, Sendable, CaseIterable, Hashable {
    case allocated
    case logical

    public var title: String {
        switch self {
        case .allocated: L10n.string("sizeMode.allocated", "Size on disk")
        case .logical: L10n.string("sizeMode.logical", "Logical size")
        }
    }
}
