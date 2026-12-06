import Foundation

/// What the user thought of an explanation.
public enum FeedbackVerdict: String, Codable, Sendable, CaseIterable, Hashable {
    case accurate
    case inaccurate

    public var title: String {
        switch self {
        case .accurate: L10n.string("feedback.accurate", "This explanation looks right")
        case .inaccurate: L10n.string("feedback.inaccurate", "This explanation is wrong")
        }
    }

    public var symbolName: String {
        switch self {
        case .accurate: "hand.thumbsup"
        case .inaccurate: "hand.thumbsdown"
        }
    }
}

/// One piece of feedback about a classification.
///
/// Feedback stays on this Mac. Nothing is uploaded, and nothing is shared unless the user turns
/// sharing on and exports the file themselves. Paths are never stored: only the generic pattern
/// produced by `PathRedactor` (for example `~/Library/Application Support/<app>/Cache`).
public struct ClassificationFeedback: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public let createdAt: Date
    /// Redacted pattern — never a real path, never a user name.
    public let genericPattern: String
    public let ruleIdentifier: String
    public let knowledgeEntryID: UUID?
    public let category: FileCategory
    public let safetyLevel: SafetyLevel
    public let verdict: FeedbackVerdict
    /// Free text the user typed. Kept locally and never included in an export.
    public let note: String?
    public let appVersion: String

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        genericPattern: String,
        ruleIdentifier: String,
        knowledgeEntryID: UUID? = nil,
        category: FileCategory,
        safetyLevel: SafetyLevel,
        verdict: FeedbackVerdict,
        note: String? = nil,
        appVersion: String
    ) {
        self.id = id
        self.createdAt = createdAt
        self.genericPattern = genericPattern
        self.ruleIdentifier = ruleIdentifier
        self.knowledgeEntryID = knowledgeEntryID
        self.category = category
        self.safetyLevel = safetyLevel
        self.verdict = verdict
        self.note = note
        self.appVersion = appVersion
    }
}

/// Stores feedback locally. Implementations must never send anything anywhere.
public protocol FeedbackRepository: Sendable {
    func all() async -> [ClassificationFeedback]
    func record(_ feedback: ClassificationFeedback) async throws
    func delete(id: UUID) async throws
    func deleteAll() async throws
}

public actor InMemoryFeedbackRepository: FeedbackRepository {
    private var storage: [ClassificationFeedback]

    public init(_ initial: [ClassificationFeedback] = []) {
        storage = initial
    }

    public func all() async -> [ClassificationFeedback] { storage }

    public func record(_ feedback: ClassificationFeedback) async throws {
        storage.removeAll { $0.genericPattern == feedback.genericPattern && $0.ruleIdentifier == feedback.ruleIdentifier }
        storage.append(feedback)
    }

    public func delete(id: UUID) async throws {
        storage.removeAll { $0.id == id }
    }

    public func deleteAll() async throws {
        storage.removeAll()
    }
}

/// Immutable view of the stored feedback, used while classifying. Feedback is treated as one more
/// piece of evidence: it can lower confidence and ask for review, and it never changes a hard rule.
public struct FeedbackSnapshot: Sendable, Hashable {
    private let byPattern: [String: ClassificationFeedback]

    public init(_ feedback: [ClassificationFeedback] = []) {
        byPattern = Dictionary(feedback.map { ($0.genericPattern, $0) }, uniquingKeysWith: { lhs, rhs in
            lhs.createdAt >= rhs.createdAt ? lhs : rhs
        })
    }

    public static let empty = FeedbackSnapshot()

    public var isEmpty: Bool { byPattern.isEmpty }
    public var count: Int { byPattern.count }

    public func feedback(forPattern pattern: String) -> ClassificationFeedback? {
        byPattern[pattern]
    }
}

public enum FeedbackExportError: Error, LocalizedError, Equatable {
    case sharingNotEnabled

    public var errorDescription: String? {
        switch self {
        case .sharingNotEnabled:
            L10n.string(
                "feedback.export.notEnabled",
                "Turn on “Share feedback with the developer” in Settings › Privacy first. Until then, feedback stays on this Mac."
            )
        }
    }
}

/// Builds the only representation of feedback that may ever leave this Mac: generic patterns, rule
/// identifiers and verdicts. No paths, no file names, no notes, no identifiers of this Mac or user.
public enum FeedbackExport {
    public struct Item: Codable, Sendable, Hashable {
        public let genericPattern: String
        public let ruleIdentifier: String
        public let knowledgeEntryID: UUID?
        public let category: FileCategory
        public let safetyLevel: SafetyLevel
        public let verdict: FeedbackVerdict
        /// Month only — an exact timestamp would be more identifying than it is useful.
        public let month: String
        public let appVersion: String
    }

    public struct Payload: Codable, Sendable, Hashable {
        public let formatVersion: Int
        public let knowledgePackVersion: Int?
        public let items: [Item]
    }

    public static func payload(
        for feedback: [ClassificationFeedback],
        sharingEnabled: Bool,
        knowledgePackVersion: Int? = nil
    ) throws -> Payload {
        guard sharingEnabled else { throw FeedbackExportError.sharingNotEnabled }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM"
        let items = feedback.map {
            Item(
                genericPattern: $0.genericPattern,
                ruleIdentifier: $0.ruleIdentifier,
                knowledgeEntryID: $0.knowledgeEntryID,
                category: $0.category,
                safetyLevel: $0.safetyLevel,
                verdict: $0.verdict,
                month: formatter.string(from: $0.createdAt),
                appVersion: $0.appVersion
            )
        }
        return Payload(formatVersion: 1, knowledgePackVersion: knowledgePackVersion, items: items)
    }

    public static func data(
        for feedback: [ClassificationFeedback],
        sharingEnabled: Bool,
        knowledgePackVersion: Int? = nil
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(payload(for: feedback, sharingEnabled: sharingEnabled, knowledgePackVersion: knowledgePackVersion))
    }
}
