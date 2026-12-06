import Foundation

/// How dangerous it would be to remove an item.
///
/// Raw values are persisted and double as the *restrictiveness* order:
/// a higher raw value is always at least as strict as a lower one. `unknown` deliberately
/// sits above `reviewRequired` so that uncertainty is never treated as permission.
public enum SafetyLevel: UInt8, Codable, Sendable, CaseIterable, Hashable, Comparable {
    /// Strong evidence the item is regenerable and not in active use.
    case safe = 0
    /// Normally regenerable, but removal can have side effects (re-downloads, slower next launch).
    case lowRisk = 1
    /// Plausibly removable, but the user must look at it.
    case reviewRequired = 2
    /// OriginLens could not determine what this is. Always requires review.
    case unknown = 3
    /// Likely user data, settings or something expensive to recreate. Never suggested.
    case highRisk = 4
    /// System-critical or sensitive (credentials, OS files). Never offered for removal.
    case protected = 5

    public static func < (lhs: SafetyLevel, rhs: SafetyLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Returns the stricter of two levels.
    public func stricter(_ other: SafetyLevel) -> SafetyLevel {
        max(self, other)
    }

    /// Stable, human-readable name used in knowledge packs and other hand-written files.
    /// (The raw value stays numeric because it is persisted in scan databases.)
    public var name: String {
        switch self {
        case .safe: "safe"
        case .lowRisk: "lowRisk"
        case .reviewRequired: "reviewRequired"
        case .unknown: "unknown"
        case .highRisk: "highRisk"
        case .protected: "protected"
        }
    }

    public init?(name: String) {
        guard let match = SafetyLevel.allCases.first(where: { $0.name.lowercased() == name.lowercased() }) else { return nil }
        self = match
    }

    public var title: String {
        switch self {
        case .safe: L10n.string("safety.safe.title", "Safe to remove")
        case .lowRisk: L10n.string("safety.lowRisk.title", "Low risk")
        case .reviewRequired: L10n.string("safety.review.title", "Review required")
        case .unknown: L10n.string("safety.unknown.title", "Unknown — review required")
        case .highRisk: L10n.string("safety.highRisk.title", "High risk")
        case .protected: L10n.string("safety.protected.title", "Protected")
        }
    }

    /// Plain-language meaning, suitable for tooltips and VoiceOver hints.
    public var summary: String {
        switch self {
        case .safe:
            L10n.string("safety.safe.summary", "Strong evidence it can be rebuilt and is not in use.")
        case .lowRisk:
            L10n.string("safety.lowRisk.summary", "Rebuilt when needed. Removing it may mean re-downloads or a slower next launch.")
        case .reviewRequired:
            L10n.string("safety.review.summary", "Probably removable — only you can confirm.")
        case .unknown:
            L10n.string("safety.unknown.summary", "Not recognized. Review it before removing anything.")
        case .highRisk:
            L10n.string("safety.highRisk.summary", "Likely your data or settings. Not suggested for cleanup.")
        case .protected:
            L10n.string("safety.protected.summary", "Part of macOS or your credentials. Never offered for removal.")
        }
    }

    /// SF Symbol used alongside color so risk is never communicated by color alone.
    public var symbolName: String {
        switch self {
        case .safe: "checkmark.seal"
        case .lowRisk: "leaf"
        case .reviewRequired: "eye"
        case .unknown: "questionmark.diamond"
        case .highRisk: "exclamationmark.triangle"
        case .protected: "lock.shield"
        }
    }

    /// Baseline risk score before item-specific evidence is applied.
    public var baseRisk: Double {
        switch self {
        case .safe: 0.05
        case .lowRisk: 0.2
        case .reviewRequired: 0.5
        case .unknown: 0.6
        case .highRisk: 0.85
        case .protected: 1.0
        }
    }

    /// Whether OriginLens may *suggest* the item in cleanup lists.
    public var isSuggestedForCleanup: Bool {
        self <= .reviewRequired
    }

    /// Whether a user may add the item to a cleanup review at all.
    /// High-risk items additionally require per-item acknowledgement in the planner.
    public var canBeReviewedForCleanup: Bool {
        self != .protected
    }
}
