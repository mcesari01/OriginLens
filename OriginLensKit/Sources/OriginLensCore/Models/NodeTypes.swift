import Foundation

/// Stable identifier of a node inside one scan tree.
public struct NodeID: RawRepresentable, Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public init(_ index: Int) {
        self.rawValue = UInt32(index)
    }

    public var index: Int { Int(rawValue) }
    public static let root = NodeID(rawValue: 0)
    public static func < (lhs: NodeID, rhs: NodeID) -> Bool { lhs.rawValue < rhs.rawValue }
    public var description: String { "#\(rawValue)" }
}

public typealias FileIdentifier = NodeID

public enum NodeKind: String, Codable, Sendable, Hashable {
    case directory
    case file
    case package
    case symbolicLink
    /// Synthetic node summarising files below the retention threshold.
    case smallItems

    public var isContainer: Bool { self == .directory || self == .package }
}

public struct NodeFlags: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let directory = NodeFlags(rawValue: 1 << 0)
    public static let package = NodeFlags(rawValue: 1 << 1)
    public static let symbolicLink = NodeFlags(rawValue: 1 << 2)
    public static let hidden = NodeFlags(rawValue: 1 << 3)
    public static let smallItems = NodeFlags(rawValue: 1 << 4)
    /// A hard link whose data was already counted elsewhere in the tree.
    public static let additionalHardLink = NodeFlags(rawValue: 1 << 5)
    /// A directory on a different volume than its parent (not descended into).
    public static let mountPoint = NodeFlags(rawValue: 1 << 6)
    /// The subtree contains something that looks like credentials or keys.
    public static let containsSensitiveItems = NodeFlags(rawValue: 1 << 7)
    /// The subtree contains a version-control repository.
    public static let containsSourceControl = NodeFlags(rawValue: 1 << 8)
    /// Moved to the Trash by OriginLens during this session.
    public static let removed = NodeFlags(rawValue: 1 << 9)
    /// Excluded from scanning by the user.
    public static let excluded = NodeFlags(rawValue: 1 << 10)
    /// The file has more than one hard link.
    public static let hardLinked = NodeFlags(rawValue: 1 << 11)
    /// Carries the `com.apple.quarantine` attribute (downloaded from the internet).
    public static let quarantined = NodeFlags(rawValue: 1 << 12)
    /// Contains a database file (SQLite, Realm, ...).
    public static let containsDatabase = NodeFlags(rawValue: 1 << 13)
    /// Content is not stored locally (for example evicted by iCloud "Optimize Mac Storage").
    /// Reading such a file would trigger a download, so OriginLens never opens it.
    public static let dataless = NodeFlags(rawValue: 1 << 14)
    /// The item is compressed by the file system.
    public static let compressed = NodeFlags(rawValue: 1 << 15)

    /// Flags that propagate from a node to all of its ancestors.
    public static let propagating: NodeFlags = [.containsSensitiveItems, .containsSourceControl, .containsDatabase]

    public var kind: NodeKind {
        if contains(.smallItems) { return .smallItems }
        if contains(.symbolicLink) { return .symbolicLink }
        if contains(.package) { return .package }
        if contains(.directory) { return .directory }
        return .file
    }
}

public enum ScanState: UInt8, Codable, Sendable, Hashable {
    /// Discovered but not yet listed.
    case pending = 0
    /// Listed; some descendants are still being scanned.
    case scanning = 1
    /// Fully scanned.
    case complete = 2
    /// Scan was cancelled or interrupted before this subtree finished.
    case partial = 3
    /// Could not be read (permissions, TCC, I/O error).
    case inaccessible = 4
    /// Intentionally not descended into (mount point, symbolic link, excluded, privacy-gated).
    case skipped = 5

    public var isFinal: Bool {
        switch self {
        case .pending, .scanning: false
        default: true
        }
    }

    public var title: String {
        switch self {
        case .pending: L10n.string("scanState.pending", "Waiting")
        case .scanning: L10n.string("scanState.scanning", "Scanning")
        case .complete: L10n.string("scanState.complete", "Complete")
        case .partial: L10n.string("scanState.partial", "Partially scanned")
        case .inaccessible: L10n.string("scanState.inaccessible", "Not accessible")
        case .skipped: L10n.string("scanState.skipped", "Skipped")
        }
    }
}

/// Traits recorded with a fast (stage 1) classification.
public struct ClassificationTraits: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    /// A rule matched this node directly.
    public static let directMatch = ClassificationTraits(rawValue: 1 << 0)
    /// Classification inherited from an ancestor rule.
    public static let inherited = ClassificationTraits(rawValue: 1 << 1)
    /// The rule claims the whole subtree (descendants inherit, the node is a cleanup unit).
    public static let subtreeRoot = ClassificationTraits(rawValue: 1 << 2)
    /// A non-overridable protected-path policy applied.
    public static let policyFloor = ClassificationTraits(rawValue: 1 << 3)
    /// Modified very recently; appears actively used.
    public static let recentlyActive = ClassificationTraits(rawValue: 1 << 4)
    /// Not modified for a long time.
    public static let stale = ClassificationTraits(rawValue: 1 << 5)
    /// Content can normally be regenerated.
    public static let reproducible = ClassificationTraits(rawValue: 1 << 6)
    /// Classification came from a fallback (extension/location) rather than a specific rule.
    public static let fallback = ClassificationTraits(rawValue: 1 << 7)
}

/// Compact (8-byte) classification stored for every node during scanning.
/// The full, explained `ClassificationResult` is derived on demand from `ruleIndex`.
public struct CompactClassification: Codable, Sendable, Hashable {
    /// 1-based index into the rule catalog; 0 means "no rule".
    public var ruleIndex: UInt16
    public var category: FileCategory
    public var safety: SafetyLevel
    /// Confidence in percent (0...100).
    public var confidencePercent: UInt8
    public var traits: ClassificationTraits

    public init(ruleIndex: UInt16, category: FileCategory, safety: SafetyLevel, confidencePercent: UInt8, traits: ClassificationTraits) {
        self.ruleIndex = ruleIndex
        self.category = category
        self.safety = safety
        self.confidencePercent = confidencePercent
        self.traits = traits
    }

    public static let unclassified = CompactClassification(
        ruleIndex: 0, category: .unknown, safety: .unknown, confidencePercent: 20, traits: [.fallback]
    )

    public var confidence: Double { Double(confidencePercent) / 100 }
    public var hasRule: Bool { ruleIndex != 0 }
}

/// Well-known files and folders found directly inside a directory. Used as sibling evidence,
/// e.g. `node_modules` next to `package.json`, or `target` next to `Cargo.toml`.
public struct ProjectMarkers: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let packageJSON = ProjectMarkers(rawValue: 1 << 0)
    public static let podfile = ProjectMarkers(rawValue: 1 << 1)
    public static let gradle = ProjectMarkers(rawValue: 1 << 2)
    public static let cargo = ProjectMarkers(rawValue: 1 << 3)
    public static let xcodeProject = ProjectMarkers(rawValue: 1 << 4)
    public static let swiftPackage = ProjectMarkers(rawValue: 1 << 5)
    public static let maven = ProjectMarkers(rawValue: 1 << 6)
    public static let dartPubspec = ProjectMarkers(rawValue: 1 << 7)
    public static let cmake = ProjectMarkers(rawValue: 1 << 8)
    public static let makefile = ProjectMarkers(rawValue: 1 << 9)
    public static let python = ProjectMarkers(rawValue: 1 << 10)
    public static let ruby = ProjectMarkers(rawValue: 1 << 11)
    public static let goModule = ProjectMarkers(rawValue: 1 << 12)
    public static let dotnet = ProjectMarkers(rawValue: 1 << 13)
    public static let gitRepository = ProjectMarkers(rawValue: 1 << 14)
    public static let pythonVirtualEnvironment = ProjectMarkers(rawValue: 1 << 15)
    public static let unityProject = ProjectMarkers(rawValue: 1 << 16)
    public static let composer = ProjectMarkers(rawValue: 1 << 17)
    public static let sensitiveFile = ProjectMarkers(rawValue: 1 << 18)
    public static let databaseFile = ProjectMarkers(rawValue: 1 << 19)
    public static let cachedirTag = ProjectMarkers(rawValue: 1 << 20)
    public static let nextConfig = ProjectMarkers(rawValue: 1 << 21)

    /// Any marker that indicates a software project.
    public static let anyProject: ProjectMarkers = [
        .packageJSON, .podfile, .gradle, .cargo, .xcodeProject, .swiftPackage, .maven, .dartPubspec,
        .cmake, .makefile, .python, .ruby, .goModule, .dotnet, .unityProject, .composer, .nextConfig,
    ]

    public var titles: [String] {
        var result: [String] = []
        let names: [(ProjectMarkers, String)] = [
            (.packageJSON, "package.json"), (.podfile, "Podfile"), (.gradle, "Gradle build file"),
            (.cargo, "Cargo.toml"), (.xcodeProject, "Xcode project"), (.swiftPackage, "Package.swift"),
            (.maven, "pom.xml"), (.dartPubspec, "pubspec.yaml"), (.cmake, "CMakeLists.txt"),
            (.makefile, "Makefile"), (.python, "Python project file"), (.ruby, "Gemfile"),
            (.goModule, "go.mod"), (.dotnet, ".NET project"), (.gitRepository, "Git repository"),
            (.pythonVirtualEnvironment, "pyvenv.cfg"), (.unityProject, "Unity project"),
            (.composer, "composer.json"), (.sensitiveFile, "credential-like file"),
            (.databaseFile, "database file"), (.cachedirTag, "CACHEDIR.TAG"), (.nextConfig, "Next.js config"),
        ]
        for (marker, name) in names where contains(marker) {
            result.append(name)
        }
        return result
    }
}
