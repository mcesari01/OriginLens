import Foundation

/// A source OriginLens used when writing a knowledge entry.
///
/// OriginLens stores the link, the publisher and the attribution metadata — never a copy of the
/// source's text. Summaries in knowledge entries are written by the curators in their own words.
public struct SourceReference: Codable, Sendable, Hashable, Identifiable {
    /// How much of the source OriginLens is allowed to use.
    public enum Usage: String, Codable, Sendable, Hashable {
        /// The curators may summarize the facts stated by the source in their own words.
        case summarized
        /// Only a manually reviewed link may be kept: the platform's terms or licence do not allow
        /// OriginLens to reuse the content (see `docs/COMMUNITY_SOURCE_POLICY.md`).
        case linkOnly

        public var title: String {
            switch self {
            case .summarized: L10n.string("source.usage.summarized", "Summarized by OriginLens")
            case .linkOnly: L10n.string("source.usage.linkOnly", "Link only — content not reused")
            }
        }
    }

    public let id: UUID
    /// A neutral, OriginLens-written description of the source. Never a copied headline.
    public let title: String
    public let url: URL
    /// Who published it, e.g. "Apple", "Homebrew", "Stack Overflow".
    public let publisher: String
    public let tier: EvidenceTier
    public let publishedAt: Date?
    /// When a curator last opened the page and confirmed it says what the entry claims.
    public let retrievedAt: Date
    /// Attribution shown in the inspector and in the attribution registry.
    public let attributionText: String?
    /// Licence of the source content, when it has one (e.g. "CC BY-SA 4.0").
    public let licenseText: String?
    public let usage: Usage

    public init(
        id: UUID,
        title: String,
        url: URL,
        publisher: String,
        tier: EvidenceTier,
        publishedAt: Date? = nil,
        retrievedAt: Date,
        attributionText: String? = nil,
        licenseText: String? = nil,
        usage: Usage = .summarized
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.publisher = publisher
        self.tier = tier
        self.publishedAt = publishedAt
        self.retrievedAt = retrievedAt
        self.attributionText = attributionText
        self.licenseText = licenseText
        self.usage = usage
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        url = try container.decode(URL.self, forKey: .url)
        publisher = try container.decode(String.self, forKey: .publisher)
        tier = try container.decode(EvidenceTier.self, forKey: .tier)
        publishedAt = try container.decodeIfPresent(Date.self, forKey: .publishedAt)
        retrievedAt = try container.decode(Date.self, forKey: .retrievedAt)
        attributionText = try container.decodeIfPresent(String.self, forKey: .attributionText)
        licenseText = try container.decodeIfPresent(String.self, forKey: .licenseText)
        usage = try container.decodeIfPresent(Usage.self, forKey: .usage) ?? .summarized
    }

    /// Host and path without query, fragment or `www.`, used to tell independent sources apart.
    public var canonicalIdentity: String {
        let host = (url.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "", options: .anchored)
        var path = url.path.lowercased()
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return host + path
    }

    /// Only `https` links are ever offered to the user (checked again by `ExternalLinkPolicy`).
    public var isSafeToOpen: Bool {
        url.scheme?.lowercased() == "https" && !(url.host ?? "").isEmpty
    }
}

/// Lifecycle of a knowledge entry.
public enum KnowledgeStatus: String, Codable, Sendable, CaseIterable, Hashable {
    /// Written but not reviewed yet. Never shipped in a pack, never used for classification.
    case draft
    /// Reviewed by a human curator and current.
    case verified
    /// Reviewed, but the sources disagree. Used, and always displayed as a conflict.
    case disputed
    /// No longer applies (for example the app changed where it stores data). Kept for reference only.
    case deprecated

    /// Whether entries with this status may influence a classification.
    public var isApplicable: Bool {
        switch self {
        case .verified, .disputed: true
        case .draft, .deprecated: false
        }
    }

    public var title: String {
        switch self {
        case .draft: L10n.string("knowledge.status.draft", "Draft")
        case .verified: L10n.string("knowledge.status.verified", "Verified")
        case .disputed: L10n.string("knowledge.status.disputed", "Sources disagree")
        case .deprecated: L10n.string("knowledge.status.deprecated", "Outdated")
        }
    }
}

/// What a folder or file holds. This is deliberately finer than `FileCategory`: the knowledge layer
/// has to tell a cache apart from application support data, settings, user data and mixed folders.
public enum KnowledgeContentKind: String, Codable, Sendable, CaseIterable, Hashable {
    /// Regenerable data kept only to make something faster.
    case cache
    /// Short-lived working files.
    case temporaryData
    /// Build outputs, downloaded dependencies, generated indexes.
    case generatedOutput
    /// Diagnostic logs.
    case logs
    /// Application support data: state an app needs, which may or may not be regenerable.
    case applicationSupport
    /// Preferences and settings. Removing them resets the app.
    case settings
    /// Content the user created or cannot recreate.
    case userData
    /// Holds both disposable and important data. Only the specific disposable parts may be removed.
    case mixed

    public var title: String {
        switch self {
        case .cache: L10n.string("knowledge.kind.cache", "Cache")
        case .temporaryData: L10n.string("knowledge.kind.temporary", "Temporary data")
        case .generatedOutput: L10n.string("knowledge.kind.generated", "Generated output")
        case .logs: L10n.string("knowledge.kind.logs", "Logs")
        case .applicationSupport: L10n.string("knowledge.kind.appSupport", "Application support data")
        case .settings: L10n.string("knowledge.kind.settings", "Settings")
        case .userData: L10n.string("knowledge.kind.userData", "User data")
        case .mixed: L10n.string("knowledge.kind.mixed", "Mixed contents")
        }
    }

    public var summary: String {
        switch self {
        case .cache:
            L10n.string("knowledge.kind.cache.summary", "Kept only to make something faster. Apps recreate it when they need it again.")
        case .temporaryData:
            L10n.string("knowledge.kind.temporary.summary", "Working files that are not meant to survive.")
        case .generatedOutput:
            L10n.string("knowledge.kind.generated.summary", "Produced from something else — a build, a download or an index — and can be produced again.")
        case .logs:
            L10n.string("knowledge.kind.logs.summary", "Diagnostic records. Useful when something goes wrong, otherwise disposable.")
        case .applicationSupport:
            L10n.string("knowledge.kind.appSupport.summary", "Data an app keeps to work properly. Some of it may be irreplaceable.")
        case .settings:
            L10n.string("knowledge.kind.settings.summary", "Preferences. Removing them resets the app to its defaults.")
        case .userData:
            L10n.string("knowledge.kind.userData.summary", "Content you created or that cannot be downloaded again.")
        case .mixed:
            L10n.string("knowledge.kind.mixed.summary", "Contains both disposable and important data, so the folder as a whole is never disposable.")
        }
    }

    /// The most permissive safety level an entry of this kind may declare, whatever its sources say.
    public var maximumDeclarableSafety: SafetyLevel {
        switch self {
        case .cache, .temporaryData, .generatedOutput, .logs: .safe
        case .applicationSupport, .mixed: .reviewRequired
        case .settings, .userData: .highRisk
        }
    }

    /// Kinds that describe data which is normally disposable.
    public var isDisposableByNature: Bool {
        switch self {
        case .cache, .temporaryData, .generatedOutput, .logs: true
        case .applicationSupport, .settings, .userData, .mixed: false
        }
    }
}

/// Whether the content comes back by itself.
public enum Regenerability: String, Codable, Sendable, CaseIterable, Hashable {
    /// Recreated automatically the next time the app runs.
    case automatic
    /// Recreated on demand — a rebuild, a re-download, a re-sync. Takes time or bandwidth.
    case onDemand
    /// Only by restoring a backup or redoing work by hand.
    case manual
    /// Cannot be recreated.
    case none

    public var title: String {
        switch self {
        case .automatic: L10n.string("knowledge.regen.automatic", "Recreated automatically")
        case .onDemand: L10n.string("knowledge.regen.onDemand", "Recreated on demand (rebuild or download)")
        case .manual: L10n.string("knowledge.regen.manual", "Only from a backup or by redoing the work")
        case .none: L10n.string("knowledge.regen.none", "Cannot be recreated")
        }
    }

    public var isReproducible: Bool {
        self == .automatic || self == .onDemand
    }
}

/// A condition OriginLens can check locally before it applies an entry.
///
/// These are the machine-checkable half of `safetyConditions`: written conditions are shown to the
/// user, requirements are also evaluated against the item in front of us.
public struct KnowledgeRequirement: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable, Hashable {
        /// The app that owns the data must not be running.
        case ownerApplicationNotRunning
        /// Nothing inside changed for at least `days` days.
        case unmodifiedForDays
        /// No database files inside (they usually mean app or user data).
        case noDatabaseFiles
        /// No version-control repository inside.
        case noSourceControl
        /// No files that look like credentials or private keys inside.
        case noCredentialFiles
        /// The item must be a folder.
        case isDirectory
    }

    public let kind: Kind
    /// Only used by `unmodifiedForDays`.
    public let days: Int?

    public init(kind: Kind, days: Int? = nil) {
        self.kind = kind
        self.days = days
    }

    public var title: String {
        switch kind {
        case .ownerApplicationNotRunning:
            return L10n.string("knowledge.requirement.notRunning", "The app that owns it is not running.")
        case .unmodifiedForDays:
            return days == 1
                ? L10n.string("knowledge.requirement.unmodified.day", "Nothing inside changed in the last day.")
                : L10n.format("knowledge.requirement.unmodified", "Nothing inside changed in the last %ld days.", days ?? 0)
        case .noDatabaseFiles:
            return L10n.string("knowledge.requirement.noDatabases", "It contains no database files.")
        case .noSourceControl:
            return L10n.string("knowledge.requirement.noRepository", "It contains no version-control repository.")
        case .noCredentialFiles:
            return L10n.string("knowledge.requirement.noCredentials", "It contains nothing that looks like credentials or keys.")
        case .isDirectory:
            return L10n.string("knowledge.requirement.directory", "It is a folder.")
        }
    }

    /// Shown when the condition does *not* hold.
    public var failureSummary: String {
        switch kind {
        case .ownerApplicationNotRunning:
            return L10n.string("knowledge.requirement.notRunning.failed", "The app that owns this data is running right now.")
        case .unmodifiedForDays:
            return days == 1
                ? L10n.string("knowledge.requirement.unmodified.failed.day", "Something inside changed in the last day.")
                : L10n.format("knowledge.requirement.unmodified.failed", "Something inside changed in the last %ld days.", days ?? 0)
        case .noDatabaseFiles:
            return L10n.string("knowledge.requirement.noDatabases.failed", "It contains database files, which do not fit this description.")
        case .noSourceControl:
            return L10n.string("knowledge.requirement.noRepository.failed", "It contains a version-control repository, which does not fit this description.")
        case .noCredentialFiles:
            return L10n.string("knowledge.requirement.noCredentials.failed", "It contains files that look like credentials or keys.")
        case .isDirectory:
            return L10n.string("knowledge.requirement.directory.failed", "This is not a folder, so the entry does not apply.")
        }
    }
}

/// One curated statement about a filesystem pattern, with the sources it rests on.
///
/// Entries never authorize deletion. They describe what something is, when removing it is safer or
/// riskier, and how strong the evidence is; the deterministic rules stay the authoritative safety layer.
public struct KnowledgeEntry: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    /// Component-wise glob, e.g. `~/Library/Application Support/*/Cache`.
    public let pattern: String
    /// Bundle identifier of the app that owns the data, when there is exactly one.
    public let applicationIdentifier: String?
    public let category: FileCategory
    /// Short, original description of what the data is for.
    public let purposeSummary: String
    /// Conditions that make removal safer, in plain language.
    public let safetyConditions: [String]
    /// Reasons not to remove it.
    public let contraindications: [String]
    /// How sure the curators are that the entry is correct, 0...1.
    public let confidence: Double
    /// The most permissive recommendation this knowledge supports. Never a promise that removal is safe.
    public let maximumRecommendedSafetyLevel: SafetyLevel
    public let sources: [SourceReference]
    /// When a curator last checked the sources and the location.
    public let lastVerifiedAt: Date
    /// macOS versions the entry was verified for: major versions ("14"), ranges ("14-15"), open ranges ("14+"), or empty for any.
    public let macOSVersions: [String]
    /// Application versions the entry was verified for, in the same notation. Empty means any.
    public let applicationVersions: [String]
    public let status: KnowledgeStatus

    // Fields beyond the minimum model, used by the inspector and by conflict handling.

    /// Short display name, e.g. "Xcode DerivedData".
    public let title: String
    public let contentKind: KnowledgeContentKind
    /// Whether the entry also describes everything inside the matched folder.
    public let appliesToDescendants: Bool
    /// Display name of the app or tool that creates the data, e.g. "Xcode".
    public let creator: String?
    public let regenerability: Regenerability
    /// Conditions OriginLens checks against the item itself.
    public let requirements: [KnowledgeRequirement]

    public init(
        id: UUID,
        pattern: String,
        applicationIdentifier: String? = nil,
        category: FileCategory,
        purposeSummary: String,
        safetyConditions: [String] = [],
        contraindications: [String] = [],
        confidence: Double,
        maximumRecommendedSafetyLevel: SafetyLevel,
        sources: [SourceReference],
        lastVerifiedAt: Date,
        macOSVersions: [String] = [],
        applicationVersions: [String] = [],
        status: KnowledgeStatus = .verified,
        title: String,
        contentKind: KnowledgeContentKind,
        appliesToDescendants: Bool = false,
        creator: String? = nil,
        regenerability: Regenerability = .onDemand,
        requirements: [KnowledgeRequirement] = []
    ) {
        self.id = id
        self.pattern = pattern
        self.applicationIdentifier = applicationIdentifier
        self.category = category
        self.purposeSummary = purposeSummary
        self.safetyConditions = safetyConditions
        self.contraindications = contraindications
        self.confidence = confidence.clamped(to: 0...1)
        self.maximumRecommendedSafetyLevel = maximumRecommendedSafetyLevel
        self.sources = sources
        self.lastVerifiedAt = lastVerifiedAt
        self.macOSVersions = macOSVersions
        self.applicationVersions = applicationVersions
        self.status = status
        self.title = title
        self.contentKind = contentKind
        self.appliesToDescendants = appliesToDescendants
        self.creator = creator
        self.regenerability = regenerability
        self.requirements = requirements
    }

    /// Sources that are documentation rather than community reports.
    public var documentationSources: [SourceReference] {
        sources.filter { $0.tier.isDocumentation }
    }

    public var communitySources: [SourceReference] {
        sources.filter { $0.tier.isCommunity || $0.tier == .modelInference }
    }

    /// Community sources that are separate discussions (same page counted once).
    public var independentCommunitySourceCount: Int {
        Set(communitySources.map(\.canonicalIdentity)).count
    }

    /// Independent sources of any kind.
    public var independentSourceCount: Int {
        Set(sources.map(\.canonicalIdentity)).count
    }

    /// The tier of the entry as a whole: the strongest documentation tier available, otherwise
    /// community consensus when at least two independent community discussions agree.
    public var evidenceTier: EvidenceTier {
        if let best = EvidenceTier.strongest(documentationSources.map(\.tier)) { return best }
        switch independentCommunitySourceCount {
        case 0: return .modelInference
        case 1: return .singleCommunityReport
        default: return .communityConsensus
        }
    }

    /// True when no documentation backs the entry.
    public var isCommunityOnly: Bool { documentationSources.isEmpty }

    /// The safety ceiling this entry may support once its tier and its content kind are taken into account.
    /// Community-only knowledge can never support anything more permissive than "Review required".
    public var supportedSafetyCeiling: SafetyLevel {
        maximumRecommendedSafetyLevel
            .stricter(evidenceTier.maximumDeclarableSafety)
            .stricter(contentKind.maximumDeclarableSafety)
    }

    public func daysSinceVerification(now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(lastVerifiedAt) / 86_400))
    }

    /// Entries are re-checked periodically; after this many days they are shown as needing a re-check.
    public static let staleAfterDays = 545

    public func isStale(now: Date) -> Bool {
        daysSinceVerification(now: now) >= Self.staleAfterDays
    }

    // MARK: Coding

    enum CodingKeys: String, CodingKey {
        case id, pattern, applicationIdentifier, category, purposeSummary, safetyConditions, contraindications
        case confidence, maximumRecommendedSafetyLevel, sources, lastVerifiedAt, macOSVersions, applicationVersions
        case status, title, contentKind, appliesToDescendants, creator, regenerability, requirements
    }

    // The safety level is written by name ("reviewRequired") so that packs can be read and reviewed
    // by people; a numeric value is still accepted. Fields added after a pack was written decode to
    // their defaults instead of failing.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        pattern = try container.decode(String.self, forKey: .pattern)
        applicationIdentifier = try container.decodeIfPresent(String.self, forKey: .applicationIdentifier)
        category = try container.decode(FileCategory.self, forKey: .category)
        purposeSummary = try container.decode(String.self, forKey: .purposeSummary)
        safetyConditions = try container.decodeIfPresent([String].self, forKey: .safetyConditions) ?? []
        contraindications = try container.decodeIfPresent([String].self, forKey: .contraindications) ?? []
        confidence = (try container.decode(Double.self, forKey: .confidence)).clamped(to: 0...1)
        if let name = try? container.decode(String.self, forKey: .maximumRecommendedSafetyLevel) {
            guard let level = SafetyLevel(name: name) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .maximumRecommendedSafetyLevel, in: container, debugDescription: "Unknown safety level “\(name)”"
                )
            }
            maximumRecommendedSafetyLevel = level
        } else {
            maximumRecommendedSafetyLevel = try container.decode(SafetyLevel.self, forKey: .maximumRecommendedSafetyLevel)
        }
        sources = try container.decodeIfPresent([SourceReference].self, forKey: .sources) ?? []
        lastVerifiedAt = try container.decode(Date.self, forKey: .lastVerifiedAt)
        macOSVersions = try container.decodeIfPresent([String].self, forKey: .macOSVersions) ?? []
        applicationVersions = try container.decodeIfPresent([String].self, forKey: .applicationVersions) ?? []
        status = try container.decodeIfPresent(KnowledgeStatus.self, forKey: .status) ?? .verified
        title = try container.decode(String.self, forKey: .title)
        contentKind = try container.decode(KnowledgeContentKind.self, forKey: .contentKind)
        appliesToDescendants = try container.decodeIfPresent(Bool.self, forKey: .appliesToDescendants) ?? false
        creator = try container.decodeIfPresent(String.self, forKey: .creator)
        regenerability = try container.decodeIfPresent(Regenerability.self, forKey: .regenerability) ?? .onDemand
        requirements = try container.decodeIfPresent([KnowledgeRequirement].self, forKey: .requirements) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(pattern, forKey: .pattern)
        try container.encodeIfPresent(applicationIdentifier, forKey: .applicationIdentifier)
        try container.encode(category, forKey: .category)
        try container.encode(purposeSummary, forKey: .purposeSummary)
        try container.encode(safetyConditions, forKey: .safetyConditions)
        try container.encode(contraindications, forKey: .contraindications)
        try container.encode(confidence, forKey: .confidence)
        try container.encode(maximumRecommendedSafetyLevel.name, forKey: .maximumRecommendedSafetyLevel)
        try container.encode(sources, forKey: .sources)
        try container.encode(lastVerifiedAt, forKey: .lastVerifiedAt)
        try container.encode(macOSVersions, forKey: .macOSVersions)
        try container.encode(applicationVersions, forKey: .applicationVersions)
        try container.encode(status, forKey: .status)
        try container.encode(title, forKey: .title)
        try container.encode(contentKind, forKey: .contentKind)
        try container.encode(appliesToDescendants, forKey: .appliesToDescendants)
        try container.encodeIfPresent(creator, forKey: .creator)
        try container.encode(regenerability, forKey: .regenerability)
        try container.encode(requirements, forKey: .requirements)
    }
}
