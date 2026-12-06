import Foundation
import OriginLensCore

/// Pre-split, lower-cased location of a node, cheap to extend for children.
public struct ClassificationLocation: Sendable, Hashable {
    public let path: String
    /// Lower-cased absolute path components (without the leading "/").
    public let components: [String]
    /// Number of leading components forming the home folder, or `nil` outside the home folder.
    public let homeComponentCount: Int?

    public init(path: String, homeComponents: [String]) {
        let standardized = PathUtilities.standardized(path)
        self.path = standardized
        let parts = standardized.lowercased().split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        components = parts
        if parts.count >= homeComponents.count && Array(parts.prefix(homeComponents.count)) == homeComponents {
            homeComponentCount = homeComponents.count
        } else {
            homeComponentCount = nil
        }
    }

    private init(path: String, components: [String], homeComponentCount: Int?) {
        self.path = path
        self.components = components
        self.homeComponentCount = homeComponentCount
    }

    public func appending(_ name: String, homeComponents: [String]) -> ClassificationLocation {
        let childComponents = components + [name.lowercased()]
        var homeCount = homeComponentCount
        if homeCount == nil && childComponents.count == homeComponents.count && childComponents == homeComponents {
            homeCount = homeComponents.count
        }
        return ClassificationLocation(
            path: PathUtilities.appending(name, to: path), components: childComponents, homeComponentCount: homeCount
        )
    }

    /// Components below the home folder, if inside it.
    public var homeRelativeComponents: ArraySlice<String>? {
        homeComponentCount.map { components[$0...] }
    }
}

/// Everything a classification provider may look at. Built from metadata only — never file contents.
public struct ClassificationContext: Sendable {
    public var location: ClassificationLocation
    public var name: String
    public var fileExtension: String
    public var kind: NodeKind
    public var flags: NodeFlags
    public var logicalSize: Int64
    public var allocatedSize: Int64
    public var modified: Date?
    /// Newest modification anywhere in the subtree (containers, after scanning).
    public var newestModified: Date?
    public var accessed: Date?
    public var created: Date?
    public var fileCount: Int
    public var parentMarkers: ProjectMarkers
    /// Markers found inside the node itself (known once a folder was listed).
    public var ownMarkers: ProjectMarkers?
    /// Classification claimed by the nearest subtree/container ancestor.
    public var inherited: CompactClassification?
    public var inheritedFromPath: String?

    // Stage 2 facts (optional, gathered by targeted analysis).
    public var bundleIdentifier: String?
    public var quarantineAgent: String?
    public var downloadSources: [String]

    public init(
        location: ClassificationLocation,
        name: String? = nil,
        kind: NodeKind,
        flags: NodeFlags = [],
        logicalSize: Int64 = 0,
        allocatedSize: Int64 = 0,
        modified: Date? = nil,
        newestModified: Date? = nil,
        accessed: Date? = nil,
        created: Date? = nil,
        fileCount: Int = 0,
        parentMarkers: ProjectMarkers = [],
        ownMarkers: ProjectMarkers? = nil,
        inherited: CompactClassification? = nil,
        inheritedFromPath: String? = nil,
        bundleIdentifier: String? = nil,
        quarantineAgent: String? = nil,
        downloadSources: [String] = []
    ) {
        self.location = location
        let resolvedName = name ?? (location.path as NSString).lastPathComponent
        self.name = resolvedName
        self.fileExtension = PathUtilities.fileExtension(of: resolvedName)
        self.kind = kind
        self.flags = flags
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.modified = modified
        self.newestModified = newestModified
        self.accessed = accessed
        self.created = created
        self.fileCount = fileCount
        self.parentMarkers = parentMarkers
        self.ownMarkers = ownMarkers
        self.inherited = inherited
        self.inheritedFromPath = inheritedFromPath
        self.bundleIdentifier = bundleIdentifier
        self.quarantineAgent = quarantineAgent
        self.downloadSources = downloadSources
    }

    public var path: String { location.path }
    public var components: [String] { location.components }
    public var homeComponentCount: Int? { location.homeComponentCount }
    public var parentName: String {
        ((location.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
    }

    /// The most recent activity signal available.
    public var latestModification: Date? {
        switch (modified, newestModified) {
        case let (a?, b?): max(a, b)
        case let (a?, nil): a
        case let (nil, b?): b
        default: nil
        }
    }
}
