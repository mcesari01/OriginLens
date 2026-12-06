import Foundation

/// What OriginLens recommends doing with an item. Actions never imply permanent deletion:
/// `moveToTrash` is the most destructive recommendation the MVP can make.
public enum RecommendedAction: String, Codable, Sendable, CaseIterable, Hashable {
    /// Nothing to do (e.g. already in the Trash, or too small to matter).
    case ignore
    /// Look at the item before deciding.
    case review
    /// Reasonable to move to the Trash after confirmation.
    case moveToTrash
    /// Consider archiving to external storage instead of removing.
    case archive
    /// Keep it; it is likely important.
    case keep
    /// Protected; OriginLens will not touch it.
    case protected

    public var title: String {
        switch self {
        case .ignore: L10n.string("action.ignore", "No action needed")
        case .review: L10n.string("action.review", "Review before removing")
        case .moveToTrash: L10n.string("action.trash", "Move to Trash")
        case .archive: L10n.string("action.archive", "Consider archiving")
        case .keep: L10n.string("action.keep", "Keep")
        case .protected: L10n.string("action.protected", "Protected — do not remove")
        }
    }

    public var symbolName: String {
        switch self {
        case .ignore: "minus.circle"
        case .review: "eye"
        case .moveToTrash: "trash"
        case .archive: "archivebox"
        case .keep: "hand.raised"
        case .protected: "lock.shield"
        }
    }

    /// Permissiveness order used by the safety guard: higher values allow more.
    public var permissiveness: Int {
        switch self {
        case .protected: 0
        case .keep: 1
        case .ignore: 2
        case .archive: 3
        case .review: 4
        case .moveToTrash: 5
        }
    }

    /// The most permissive action a given safety level may carry.
    public static func mostPermissive(for level: SafetyLevel) -> RecommendedAction {
        switch level {
        case .safe, .lowRisk: .moveToTrash
        case .reviewRequired, .unknown: .review
        // Archiving never removes data, so it is allowed as advice for high-risk items.
        case .highRisk: .archive
        case .protected: .protected
        }
    }

    /// Clamps this action so it is never more permissive than the safety level allows.
    public func clamped(to level: SafetyLevel) -> RecommendedAction {
        let ceiling = RecommendedAction.mostPermissive(for: level)
        return permissiveness > ceiling.permissiveness ? ceiling : self
    }
}
