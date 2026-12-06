import Foundation

public enum PermissionStatus: String, Codable, Sendable, Hashable {
    case granted
    case denied
    case notDetermined
    case notApplicable
}

/// Snapshot of what OriginLens can currently read.
public struct PermissionState: Codable, Sendable, Hashable {
    public var fullDiskAccess: PermissionStatus
    /// Folders the user granted through an open panel and that are stored as bookmarks.
    public var bookmarkedFolders: [String]
    public var isSandboxed: Bool

    public init(fullDiskAccess: PermissionStatus = .notDetermined, bookmarkedFolders: [String] = [], isSandboxed: Bool = false) {
        self.fullDiskAccess = fullDiskAccess
        self.bookmarkedFolders = bookmarkedFolders
        self.isSandboxed = isSandboxed
    }
}

/// Optional intelligence features. Everything is off by default; remote processing additionally
/// requires explicit, recorded consent.
public struct IntelligenceSettings: Codable, Sendable, Hashable {
    public var localModelEnabled: Bool
    public var remoteProviderEnabled: Bool
    public var remoteConsentGrantedAt: Date?
    /// When remote processing is enabled, send only redacted paths (never file contents).
    public var redactPathsForRemote: Bool
    /// Use the bundled, offline knowledge base when explaining items. On by default; no network is involved.
    public var knowledgeBaseEnabled: Bool
    /// Allow OriginLens to prepare a redacted feedback file for sharing. Off by default; feedback
    /// is always stored locally and is never uploaded — the user exports the file themselves.
    public var feedbackSharingOptIn: Bool

    public init(
        localModelEnabled: Bool = false,
        remoteProviderEnabled: Bool = false,
        remoteConsentGrantedAt: Date? = nil,
        redactPathsForRemote: Bool = true,
        knowledgeBaseEnabled: Bool = true,
        feedbackSharingOptIn: Bool = false
    ) {
        self.localModelEnabled = localModelEnabled
        self.remoteProviderEnabled = remoteProviderEnabled
        self.remoteConsentGrantedAt = remoteConsentGrantedAt
        self.redactPathsForRemote = redactPathsForRemote
        self.knowledgeBaseEnabled = knowledgeBaseEnabled
        self.feedbackSharingOptIn = feedbackSharingOptIn
    }

    // Tolerant decoding: settings written by older versions must never reset the user's choices.
    public init(from decoder: any Decoder) throws {
        let defaults = IntelligenceSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        localModelEnabled = try container.decodeIfPresent(Bool.self, forKey: .localModelEnabled) ?? defaults.localModelEnabled
        remoteProviderEnabled = try container.decodeIfPresent(Bool.self, forKey: .remoteProviderEnabled) ?? defaults.remoteProviderEnabled
        remoteConsentGrantedAt = try container.decodeIfPresent(Date.self, forKey: .remoteConsentGrantedAt)
        redactPathsForRemote = try container.decodeIfPresent(Bool.self, forKey: .redactPathsForRemote) ?? defaults.redactPathsForRemote
        knowledgeBaseEnabled = try container.decodeIfPresent(Bool.self, forKey: .knowledgeBaseEnabled) ?? defaults.knowledgeBaseEnabled
        feedbackSharingOptIn = try container.decodeIfPresent(Bool.self, forKey: .feedbackSharingOptIn) ?? defaults.feedbackSharingOptIn
    }

    public var remoteProcessingAllowed: Bool {
        remoteProviderEnabled && remoteConsentGrantedAt != nil
    }
}

public struct UserSettings: Codable, Sendable, Hashable {
    public var hasCompletedOnboarding: Bool
    public var lastScopeKind: ScanScopeKind
    public var customScopePath: String?
    public var exclusions: [String]
    public var includeAppContainers: Bool
    public var crossVolumes: Bool
    public var retentionThreshold: Int64
    public var minimumSuggestionSize: Int64
    public var sizeMode: SizeMode
    public var duplicateOptions: DuplicateScanOptions
    public var diagnosticPathLogging: Bool
    public var intelligence: IntelligenceSettings
    public var reduceVisualizationMotion: Bool

    public init(
        hasCompletedOnboarding: Bool = false,
        lastScopeKind: ScanScopeKind = .home,
        customScopePath: String? = nil,
        exclusions: [String] = [],
        includeAppContainers: Bool = false,
        crossVolumes: Bool = false,
        retentionThreshold: Int64 = ScanScope.defaultRetentionThreshold,
        minimumSuggestionSize: Int64 = 1_048_576,
        sizeMode: SizeMode = .allocated,
        duplicateOptions: DuplicateScanOptions = DuplicateScanOptions(),
        diagnosticPathLogging: Bool = false,
        intelligence: IntelligenceSettings = IntelligenceSettings(),
        reduceVisualizationMotion: Bool = false
    ) {
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.lastScopeKind = lastScopeKind
        self.customScopePath = customScopePath
        self.exclusions = exclusions
        self.includeAppContainers = includeAppContainers
        self.crossVolumes = crossVolumes
        self.retentionThreshold = retentionThreshold
        self.minimumSuggestionSize = minimumSuggestionSize
        self.sizeMode = sizeMode
        self.duplicateOptions = duplicateOptions
        self.diagnosticPathLogging = diagnosticPathLogging
        self.intelligence = intelligence
        self.reduceVisualizationMotion = reduceVisualizationMotion
    }

    public static let `default` = UserSettings()

    // Tolerant decoding: settings written by older versions must never reset the user's choices.
    public init(from decoder: any Decoder) throws {
        let defaults = UserSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? defaults.hasCompletedOnboarding
        lastScopeKind = try container.decodeIfPresent(ScanScopeKind.self, forKey: .lastScopeKind) ?? defaults.lastScopeKind
        customScopePath = try container.decodeIfPresent(String.self, forKey: .customScopePath)
        exclusions = try container.decodeIfPresent([String].self, forKey: .exclusions) ?? defaults.exclusions
        includeAppContainers = try container.decodeIfPresent(Bool.self, forKey: .includeAppContainers) ?? defaults.includeAppContainers
        crossVolumes = try container.decodeIfPresent(Bool.self, forKey: .crossVolumes) ?? defaults.crossVolumes
        retentionThreshold = try container.decodeIfPresent(Int64.self, forKey: .retentionThreshold) ?? defaults.retentionThreshold
        minimumSuggestionSize = try container.decodeIfPresent(Int64.self, forKey: .minimumSuggestionSize) ?? defaults.minimumSuggestionSize
        sizeMode = try container.decodeIfPresent(SizeMode.self, forKey: .sizeMode) ?? defaults.sizeMode
        duplicateOptions = try container.decodeIfPresent(DuplicateScanOptions.self, forKey: .duplicateOptions) ?? defaults.duplicateOptions
        diagnosticPathLogging = try container.decodeIfPresent(Bool.self, forKey: .diagnosticPathLogging) ?? defaults.diagnosticPathLogging
        intelligence = try container.decodeIfPresent(IntelligenceSettings.self, forKey: .intelligence) ?? defaults.intelligence
        reduceVisualizationMotion = try container.decodeIfPresent(Bool.self, forKey: .reduceVisualizationMotion) ?? defaults.reduceVisualizationMotion
    }
}
