import Foundation

/// Which application probably owns an item, and how sure OriginLens is.
public struct ApplicationOwnership: Codable, Sendable, Hashable {
    public enum Source: String, Codable, Sendable {
        case rule
        case bundleIdentifier
        case applicationBundle
        case quarantine
        case downloadSource
    }

    public var displayName: String
    public var bundleIdentifier: String?
    public var isInstalled: Bool?
    public var isRunning: Bool?
    public var source: Source

    public init(displayName: String, bundleIdentifier: String? = nil, isInstalled: Bool? = nil, isRunning: Bool? = nil, source: Source) {
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.isInstalled = isInstalled
        self.isRunning = isRunning
        self.source = source
    }
}

/// Stage 2 metadata gathered for a single inspected item. Collected on demand, never for every file.
/// Reads attributes and small metadata (Info.plist, code signature) only — never document contents.
public struct DeepMetadata: Codable, Sendable, Hashable {
    public var typeIdentifier: String?
    public var typeDescription: String?
    public var ownerName: String?
    public var groupName: String?
    public var permissions: String?
    public var linkCount: Int?
    public var fileIdentifier: UInt64?
    public var volumeIdentifier: String?
    public var volumeName: String?
    public var isHidden: Bool
    public var isPackage: Bool
    public var isSymbolicLink: Bool
    public var symbolicLinkDestination: String?
    public var bundleIdentifier: String?
    public var bundleName: String?
    public var bundleVersion: String?
    public var codeSignature: String?
    public var extendedAttributeNames: [String]
    public var quarantineAgent: String?
    public var quarantineDate: Date?
    public var downloadSources: [String]
    public var isDataless: Bool
    public var errors: [String]

    public init(
        typeIdentifier: String? = nil,
        typeDescription: String? = nil,
        ownerName: String? = nil,
        groupName: String? = nil,
        permissions: String? = nil,
        linkCount: Int? = nil,
        fileIdentifier: UInt64? = nil,
        volumeIdentifier: String? = nil,
        volumeName: String? = nil,
        isHidden: Bool = false,
        isPackage: Bool = false,
        isSymbolicLink: Bool = false,
        symbolicLinkDestination: String? = nil,
        bundleIdentifier: String? = nil,
        bundleName: String? = nil,
        bundleVersion: String? = nil,
        codeSignature: String? = nil,
        extendedAttributeNames: [String] = [],
        quarantineAgent: String? = nil,
        quarantineDate: Date? = nil,
        downloadSources: [String] = [],
        isDataless: Bool = false,
        errors: [String] = []
    ) {
        self.typeIdentifier = typeIdentifier
        self.typeDescription = typeDescription
        self.ownerName = ownerName
        self.groupName = groupName
        self.permissions = permissions
        self.linkCount = linkCount
        self.fileIdentifier = fileIdentifier
        self.volumeIdentifier = volumeIdentifier
        self.volumeName = volumeName
        self.isHidden = isHidden
        self.isPackage = isPackage
        self.isSymbolicLink = isSymbolicLink
        self.symbolicLinkDestination = symbolicLinkDestination
        self.bundleIdentifier = bundleIdentifier
        self.bundleName = bundleName
        self.bundleVersion = bundleVersion
        self.codeSignature = codeSignature
        self.extendedAttributeNames = extendedAttributeNames
        self.quarantineAgent = quarantineAgent
        self.quarantineDate = quarantineDate
        self.downloadSources = downloadSources
        self.isDataless = isDataless
        self.errors = errors
    }
}
