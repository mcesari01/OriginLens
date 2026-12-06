import Foundation

/// Compares version strings such as "26.0.1" against the notation used by knowledge entries:
/// `"14"` (that major version), `"14.2"` (that minor version), `"14+"` (that version or newer),
/// `"13-15"` (inclusive range of major versions). An empty list means "any version".
public enum VersionRequirement {
    public static func components(of version: String) -> [Int] {
        version.split(whereSeparator: { $0 == "." || $0 == " " })
            .prefix(4)
            .compactMap { Int($0.filter(\.isNumber)) }
    }

    static func compare(_ lhs: [Int], _ rhs: [Int]) -> ComparisonResult {
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
        }
        return .orderedSame
    }

    public static func matches(_ version: String, pattern: String) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != "*" else { return true }
        let value = components(of: version)
        guard !value.isEmpty else { return false }

        if trimmed.hasSuffix("+") {
            let lower = components(of: String(trimmed.dropLast()))
            return compare(value, lower) != .orderedAscending
        }
        if let dash = trimmed.firstIndex(of: "-"), dash != trimmed.startIndex {
            let lower = components(of: String(trimmed[trimmed.startIndex..<dash]))
            let upperText = String(trimmed[trimmed.index(after: dash)...])
            let upper = components(of: upperText)
            guard !lower.isEmpty, !upper.isEmpty else { return false }
            // The upper bound is inclusive at the precision it was written with: "13-15" covers 15.4.
            let ceiling = upper + [Int.max]
            return compare(value, lower) != .orderedAscending && compare(value, ceiling) != .orderedDescending
        }
        let expected = components(of: trimmed)
        guard !expected.isEmpty else { return false }
        return Array(value.prefix(expected.count)) == expected
    }

    public static func matches(_ version: String?, patterns: [String]) -> Bool? {
        guard !patterns.isEmpty else { return true }
        guard let version, !version.isEmpty else { return nil }
        return patterns.contains { matches(version, pattern: $0) }
    }
}

/// Everything the knowledge layer contributed to one classification, ready to be displayed in the
/// "Why does OriginLens think this?" section of the inspector.
public struct KnowledgeAssessment: Codable, Sendable, Hashable {
    /// Whether an entry was verified for the versions in use here.
    public enum VersionApplicability: String, Codable, Sendable, Hashable {
        case applies
        case notVerifiedForThisVersion
        case versionUnknown

        public var note: String? {
            switch self {
            case .applies: nil
            case .notVerifiedForThisVersion:
                L10n.string("knowledge.version.unverified", "This information was not verified for the version you are running, so it may be out of date.")
            case .versionUnknown:
                L10n.string("knowledge.version.unknown", "OriginLens could not determine which version created this data, so the information may not apply.")
            }
        }
    }

    /// One entry that matched, with everything computed for the item in front of us.
    public struct Match: Codable, Sendable, Hashable, Identifiable {
        public let entry: KnowledgeEntry
        /// Tier of the entry as a whole (documentation beats community).
        public let tier: EvidenceTier
        public let independentSourceCount: Int
        public let independentCommunitySourceCount: Int
        public let daysSinceVerification: Int
        public let isStale: Bool
        public let macOSApplicability: VersionApplicability
        public let applicationApplicability: VersionApplicability
        /// Local conditions from the entry that are *not* met for this item.
        public let unmetRequirements: [KnowledgeRequirement]
        /// Whether the entry matched the item itself or an ancestor that covers its contents.
        public let matchedAncestorPath: String?
        public let isPrimary: Bool

        public init(
            entry: KnowledgeEntry,
            tier: EvidenceTier,
            independentSourceCount: Int,
            independentCommunitySourceCount: Int,
            daysSinceVerification: Int,
            isStale: Bool,
            macOSApplicability: VersionApplicability,
            applicationApplicability: VersionApplicability,
            unmetRequirements: [KnowledgeRequirement],
            matchedAncestorPath: String?,
            isPrimary: Bool
        ) {
            self.entry = entry
            self.tier = tier
            self.independentSourceCount = independentSourceCount
            self.independentCommunitySourceCount = independentCommunitySourceCount
            self.daysSinceVerification = daysSinceVerification
            self.isStale = isStale
            self.macOSApplicability = macOSApplicability
            self.applicationApplicability = applicationApplicability
            self.unmetRequirements = unmetRequirements
            self.matchedAncestorPath = matchedAncestorPath
            self.isPrimary = isPrimary
        }

        public var id: UUID { entry.id }
        public var isCommunityOnly: Bool { entry.isCommunityOnly }
        public var verificationText: String {
            L10n.format("knowledge.lastVerified", "Last verified %@", entry.lastVerifiedAt.formatted(date: .abbreviated, time: .omitted))
        }
    }

    /// A disagreement OriginLens found. Conflicts are always displayed, never resolved silently.
    public struct Conflict: Codable, Sendable, Hashable, Identifiable {
        public enum Kind: String, Codable, Sendable, Hashable {
            /// Two knowledge entries describe the same item differently.
            case betweenEntries
            /// The knowledge base disagrees with OriginLens's own rule.
            case withBuiltInRule
            /// What is actually inside the item contradicts the entry.
            case withLocalEvidence
            /// The entry itself is marked as disputed by its curators.
            case disputedEntry
            /// You told OriginLens that an explanation like this was wrong.
            case withUserFeedback

            public var title: String {
                switch self {
                case .betweenEntries: L10n.string("knowledge.conflict.entries", "Sources disagree")
                case .withBuiltInRule: L10n.string("knowledge.conflict.rule", "Sources disagree with OriginLens's rule")
                case .withLocalEvidence: L10n.string("knowledge.conflict.local", "What is inside does not match the description")
                case .disputedEntry: L10n.string("knowledge.conflict.disputed", "This entry is disputed")
                case .withUserFeedback: L10n.string("knowledge.conflict.feedback", "You reported this explanation as wrong")
                }
            }
        }

        public let kind: Kind
        public let summary: String
        /// The competing statements, strongest evidence first.
        public let claims: [String]

        public init(kind: Kind, summary: String, claims: [String]) {
            self.kind = kind
            self.summary = summary
            self.claims = claims
        }

        public var id: String { "\(kind.rawValue)|\(summary)" }
    }

    /// Identifier of the knowledge pack that produced this assessment.
    public let packIdentifier: String
    public let packVersion: Int
    public let matches: [Match]
    public let conflicts: [Conflict]
    /// Strongest tier among the matched entries; `modelInference` when nothing matched.
    public let tier: EvidenceTier
    public let isCommunityInformed: Bool
    /// True when *no* documentation backs any matched entry.
    public let isCommunityOnly: Bool
    /// Plain-language paragraph shown at the top of the section.
    public let headline: String
    /// Plain-language explanation of what is still uncertain.
    public let uncertaintyExplanation: String
    /// Staleness, version and feedback notes.
    public let notes: [String]
    /// Whether the knowledge layer made the recommendation stricter than the rule alone.
    public let tightenedSafety: Bool
    /// Whether the knowledge layer named an item the rules did not recognize.
    public let recognizedUnknownItem: Bool

    public init(
        packIdentifier: String,
        packVersion: Int,
        matches: [Match],
        conflicts: [Conflict],
        tier: EvidenceTier,
        isCommunityInformed: Bool,
        isCommunityOnly: Bool,
        headline: String,
        uncertaintyExplanation: String,
        notes: [String],
        tightenedSafety: Bool,
        recognizedUnknownItem: Bool
    ) {
        self.packIdentifier = packIdentifier
        self.packVersion = packVersion
        self.matches = matches
        self.conflicts = conflicts
        self.tier = tier
        self.isCommunityInformed = isCommunityInformed
        self.isCommunityOnly = isCommunityOnly
        self.headline = headline
        self.uncertaintyExplanation = uncertaintyExplanation
        self.notes = notes
        self.tightenedSafety = tightenedSafety
        self.recognizedUnknownItem = recognizedUnknownItem
    }

    public var primaryMatch: Match? {
        matches.first { $0.isPrimary } ?? matches.first
    }

    /// Every source behind the assessment, strongest first, each listed once.
    public var sources: [SourceReference] {
        var seen = Set<UUID>()
        var result: [SourceReference] = []
        for match in matches {
            for source in match.entry.sources where seen.insert(source.id).inserted {
                result.append(source)
            }
        }
        return result.sorted { ($0.tier.priority, $0.publisher) < ($1.tier.priority, $1.publisher) }
    }

    /// Number of independent sources behind the assessment (the same page is only counted once).
    public var independentSourceCount: Int {
        Set(sources.map(\.canonicalIdentity)).count
    }

    public var independentCommunitySourceCount: Int {
        Set(sources.filter { $0.tier.isCommunity }.map(\.canonicalIdentity)).count
    }

    public var hasConflicts: Bool { !conflicts.isEmpty }
}
