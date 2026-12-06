import Foundation
import OriginLensCore
import OriginLensKnowledge

/// A problem found while curating. Errors stop a pack from being built.
public struct PipelineIssue: Sendable, Hashable, CustomStringConvertible {
    public enum Severity: String, Sendable, Hashable {
        case error
        case warning
    }

    public let severity: Severity
    public let stage: String
    public let subject: String
    public let message: String

    public init(_ severity: Severity, stage: String, subject: String, message: String) {
        self.severity = severity
        self.stage = stage
        self.subject = subject
        self.message = message
    }

    public static func error(_ stage: String, _ subject: String, _ message: String) -> PipelineIssue {
        PipelineIssue(.error, stage: stage, subject: subject, message: message)
    }

    public static func warning(_ stage: String, _ subject: String, _ message: String) -> PipelineIssue {
        PipelineIssue(.warning, stage: stage, subject: subject, message: message)
    }

    public var description: String {
        "\(severity == .error ? "error" : "warning"): [\(stage)] \(subject): \(message)"
    }
}

extension Array where Element == PipelineIssue {
    public var errors: [PipelineIssue] { filter { $0.severity == .error } }
    public var hasErrors: Bool { contains { $0.severity == .error } }
}

public enum PipelineError: Error, LocalizedError {
    case missingInput(String)
    case invalidInput(String)
    case validationFailed([PipelineIssue])

    public var errorDescription: String? {
        switch self {
        case .missingInput(let path): "Missing input file: \(path)"
        case .invalidInput(let reason): "Invalid input: \(reason)"
        case .validationFailed(let issues): "Validation failed:\n" + issues.map(\.description).joined(separator: "\n")
        }
    }
}

// MARK: - Input records (what curators write by hand)

/// Safety levels are written by name in curated files ("reviewRequired"), because a number in a
/// hand-edited file is an invitation to get it wrong. Numbers are still accepted.
public struct NamedSafetyLevel: Codable, Sendable, Hashable {
    public let value: SafetyLevel

    public init(_ value: SafetyLevel) {
        self.value = value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let name = try? container.decode(String.self) {
            guard let level = SafetyLevel(name: name) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown safety level “\(name)”")
            }
            value = level
        } else {
            value = try container.decode(SafetyLevel.self)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value.name)
    }
}

/// A source that was opened, read and recorded by a human curator.
public struct SourceRecord: Codable, Sendable, Hashable {
    public let key: String
    /// Written by the curator, never copied from the page headline.
    public let title: String
    public let url: URL
    public let publisher: String
    public let adapter: SourceAdapterKind
    public let tier: EvidenceTier?
    public let publishedAt: String?
    public let retrievedAt: String
    public let attributionText: String?
    public let licenseText: String?
    public let usage: SourceReference.Usage?
    /// Free-form curator note; stays in the pipeline and never ships in the pack.
    public let notes: String?

    public init(
        key: String, title: String, url: URL, publisher: String, adapter: SourceAdapterKind,
        tier: EvidenceTier? = nil, publishedAt: String? = nil, retrievedAt: String,
        attributionText: String? = nil, licenseText: String? = nil,
        usage: SourceReference.Usage? = nil, notes: String? = nil
    ) {
        self.key = key
        self.title = title
        self.url = url
        self.publisher = publisher
        self.adapter = adapter
        self.tier = tier
        self.publishedAt = publishedAt
        self.retrievedAt = retrievedAt
        self.attributionText = attributionText
        self.licenseText = licenseText
        self.usage = usage
        self.notes = notes
    }
}

/// One statement a curator extracted from one or more sources, in the curator's own words.
public struct ClaimRecord: Codable, Sendable, Hashable {
    public enum Stance: String, Codable, Sendable, Hashable {
        case supports
        case qualifies
        case contradicts
    }

    public let key: String
    /// Short, original summary. Never a quotation.
    public let statement: String
    public let stance: Stance
    public let sourceKeys: [String]
    public let reviewedBy: String
    public let reviewedAt: String
    public let notes: String?

    public init(
        key: String, statement: String, stance: Stance, sourceKeys: [String],
        reviewedBy: String, reviewedAt: String, notes: String? = nil
    ) {
        self.key = key
        self.statement = statement
        self.stance = stance
        self.sourceKeys = sourceKeys
        self.reviewedBy = reviewedBy
        self.reviewedAt = reviewedAt
        self.notes = notes
    }
}

/// The entry a curator wants to publish, referring to claims rather than to sources directly.
public struct EntryRecord: Codable, Sendable, Hashable {
    public let key: String
    public let title: String
    public let pattern: String
    public let category: FileCategory
    public let contentKind: KnowledgeContentKind
    public let creator: String?
    public let applicationIdentifier: String?
    public let regenerability: Regenerability
    public let appliesToDescendants: Bool?
    /// The claim whose statement becomes the entry's purpose summary.
    public let purposeClaim: String
    /// Further claims that support or qualify the entry.
    public let supportingClaims: [String]?
    public let safetyConditions: [String]?
    public let contraindications: [String]?
    public let confidence: Double
    public let maximumRecommendedSafetyLevel: NamedSafetyLevel
    public let macOSVersions: [String]?
    public let applicationVersions: [String]?
    public let requirements: [KnowledgeRequirement]?
    public let status: KnowledgeStatus?
    public let lastVerifiedAt: String

    public init(
        key: String, title: String, pattern: String, category: FileCategory, contentKind: KnowledgeContentKind,
        creator: String? = nil, applicationIdentifier: String? = nil, regenerability: Regenerability = .onDemand,
        appliesToDescendants: Bool? = nil, purposeClaim: String, supportingClaims: [String]? = nil,
        safetyConditions: [String]? = nil, contraindications: [String]? = nil, confidence: Double,
        maximumRecommendedSafetyLevel: NamedSafetyLevel, macOSVersions: [String]? = nil, applicationVersions: [String]? = nil,
        requirements: [KnowledgeRequirement]? = nil, status: KnowledgeStatus? = nil, lastVerifiedAt: String
    ) {
        self.key = key
        self.title = title
        self.pattern = pattern
        self.category = category
        self.contentKind = contentKind
        self.creator = creator
        self.applicationIdentifier = applicationIdentifier
        self.regenerability = regenerability
        self.appliesToDescendants = appliesToDescendants
        self.purposeClaim = purposeClaim
        self.supportingClaims = supportingClaims
        self.safetyConditions = safetyConditions
        self.contraindications = contraindications
        self.confidence = confidence
        self.maximumRecommendedSafetyLevel = maximumRecommendedSafetyLevel
        self.macOSVersions = macOSVersions
        self.applicationVersions = applicationVersions
        self.requirements = requirements
        self.status = status
        self.lastVerifiedAt = lastVerifiedAt
    }
}

/// A human review of one entry. The build refuses entries that were changed after they were reviewed.
public struct ReviewRecord: Codable, Sendable, Hashable {
    public struct Checklist: Codable, Sendable, Hashable {
        public let platformTermsChecked: Bool
        public let summariesAreOriginal: Bool
        public let noLongExcerpts: Bool
        public let sourcesOpenedAndRead: Bool
        public let safetyLevelJustified: Bool

        public init(
            platformTermsChecked: Bool, summariesAreOriginal: Bool, noLongExcerpts: Bool,
            sourcesOpenedAndRead: Bool, safetyLevelJustified: Bool
        ) {
            self.platformTermsChecked = platformTermsChecked
            self.summariesAreOriginal = summariesAreOriginal
            self.noLongExcerpts = noLongExcerpts
            self.sourcesOpenedAndRead = sourcesOpenedAndRead
            self.safetyLevelJustified = safetyLevelJustified
        }

        public var isComplete: Bool {
            platformTermsChecked && summariesAreOriginal && noLongExcerpts && sourcesOpenedAndRead && safetyLevelJustified
        }
    }

    public let entryKey: String
    /// Hash of the entry and its claims at review time.
    public let contentHash: String
    public let reviewer: String
    public let reviewedAt: String
    public let decision: String
    public let checklist: Checklist
    public let notes: String?

    public init(
        entryKey: String, contentHash: String, reviewer: String, reviewedAt: String,
        decision: String, checklist: Checklist, notes: String? = nil
    ) {
        self.entryKey = entryKey
        self.contentHash = contentHash
        self.reviewer = reviewer
        self.reviewedAt = reviewedAt
        self.decision = decision
        self.checklist = checklist
        self.notes = notes
    }
}

/// The record of a human reading a platform's current terms before its content is used.
public struct PlatformTermsRecord: Codable, Sendable, Hashable {
    public enum Decision: String, Codable, Sendable, Hashable {
        /// Facts may be summarized in the curator's own words.
        case summariesAllowed
        /// Only a manually reviewed link may be stored.
        case linkOnly
        /// The platform must not be used at all.
        case doNotUse
    }

    public let platform: String
    public let hosts: [String]
    public let termsURLs: [URL]
    public let reviewedBy: String
    public let reviewedAt: String
    public let decision: Decision
    /// Whether this platform's adapter may be used at all. A platform whose terms nobody has been able
    /// to confirm stays disabled: its sources are refused instead of being quietly accepted.
    public let enabled: Bool?
    public let licenseRequirement: String?
    public let attributionRequirement: String?
    public let notes: String?

    public init(
        platform: String, hosts: [String], termsURLs: [URL], reviewedBy: String, reviewedAt: String,
        decision: Decision, enabled: Bool? = true, licenseRequirement: String? = nil,
        attributionRequirement: String? = nil, notes: String? = nil
    ) {
        self.platform = platform
        self.hosts = hosts
        self.termsURLs = termsURLs
        self.reviewedBy = reviewedBy
        self.reviewedAt = reviewedAt
        self.decision = decision
        self.enabled = enabled
        self.licenseRequirement = licenseRequirement
        self.attributionRequirement = attributionRequirement
        self.notes = notes
    }
}

/// One expected outcome, used as a regression test for the published pack.
public struct RegressionCase: Codable, Sendable, Hashable {
    public let path: String
    public let expectedEntryKey: String?
    /// The classification must never be more permissive than this.
    public let mustNotBeMorePermissiveThan: NamedSafetyLevel?
    public let expectedTier: EvidenceTier?
    public let expectedContentKind: KnowledgeContentKind?
    public let notes: String?

    public init(
        path: String, expectedEntryKey: String? = nil, mustNotBeMorePermissiveThan: NamedSafetyLevel? = nil,
        expectedTier: EvidenceTier? = nil, expectedContentKind: KnowledgeContentKind? = nil, notes: String? = nil
    ) {
        self.path = path
        self.expectedEntryKey = expectedEntryKey
        self.mustNotBeMorePermissiveThan = mustNotBeMorePermissiveThan
        self.expectedTier = expectedTier
        self.expectedContentKind = expectedContentKind
        self.notes = notes
    }
}

// MARK: - Loading

/// Everything the pipeline reads from disk.
public struct PipelineInputs: Sendable {
    public let root: URL
    public let sources: [SourceRecord]
    public let claims: [ClaimRecord]
    public let entries: [EntryRecord]
    public let reviews: [ReviewRecord]
    public let platformTerms: [PlatformTermsRecord]
    public let regressionCases: [RegressionCase]

    public init(
        root: URL, sources: [SourceRecord], claims: [ClaimRecord], entries: [EntryRecord],
        reviews: [ReviewRecord], platformTerms: [PlatformTermsRecord], regressionCases: [RegressionCase]
    ) {
        self.root = root
        self.sources = sources
        self.claims = claims
        self.entries = entries
        self.reviews = reviews
        self.platformTerms = platformTerms
        self.regressionCases = regressionCases
    }

    public static func load(from root: URL) throws -> PipelineInputs {
        let decoder = JSONDecoder()
        func read<T: Decodable>(_ relativePath: String, as type: T.Type, optional: Bool = false) throws -> T? {
            let url = root.appendingPathComponent(relativePath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                if optional { return nil }
                throw PipelineError.missingInput(url.path)
            }
            do {
                return try decoder.decode(T.self, from: try Data(contentsOf: url))
            } catch {
                throw PipelineError.invalidInput("\(relativePath): \(error)")
            }
        }
        func readDirectory<T: Decodable>(_ relativePath: String, as type: T.Type) throws -> [T] {
            let directory = root.appendingPathComponent(relativePath)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
            var result: [T] = []
            for name in names.sorted() where name.hasSuffix(".json") {
                let url = directory.appendingPathComponent(name)
                do {
                    result += try decoder.decode([T].self, from: try Data(contentsOf: url))
                } catch {
                    throw PipelineError.invalidInput("\(relativePath)/\(name): \(error)")
                }
            }
            return result
        }

        let sources = try read("Sources/registry.json", as: [SourceRecord].self) ?? []
        let claims = try readDirectory("claims", as: ClaimRecord.self)
        let entries = try readDirectory("entries", as: EntryRecord.self)
        let reviews = try read("reviews/reviews.json", as: [ReviewRecord].self, optional: true) ?? []
        let terms = try read("policy/platform-terms.json", as: [PlatformTermsRecord].self) ?? []
        let regression = try read("regression/cases.json", as: [RegressionCase].self, optional: true) ?? []

        return PipelineInputs(
            root: root, sources: sources, claims: claims, entries: entries,
            reviews: reviews, platformTerms: terms, regressionCases: regression
        )
    }

    public func source(forKey key: String) -> SourceRecord? { sources.first { $0.key == key } }
    public func claim(forKey key: String) -> ClaimRecord? { claims.first { $0.key == key } }
}
