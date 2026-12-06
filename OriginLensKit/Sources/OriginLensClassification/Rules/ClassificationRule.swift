import Foundation
import OriginLensCore

/// Which kinds of nodes a rule applies to.
public struct KindFilter: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let file = KindFilter(rawValue: 1 << 0)
    public static let directory = KindFilter(rawValue: 1 << 1)
    public static let package = KindFilter(rawValue: 1 << 2)
    public static let symbolicLink = KindFilter(rawValue: 1 << 3)

    public static let containers: KindFilter = [.directory, .package]
    public static let any: KindFilter = [.file, .directory, .package]

    func allows(_ kind: NodeKind) -> Bool {
        switch kind {
        case .file: contains(.file)
        case .directory: contains(.directory)
        case .package: contains(.package)
        case .symbolicLink: contains(.symbolicLink)
        case .smallItems: false
        }
    }
}

/// How a rule's classification relates to the matched node's descendants.
public enum RuleScope: Sendable, Hashable {
    /// Applies to the matched node only.
    case item
    /// Descendants inherit the classification, and no other rules are evaluated inside
    /// (except refinement rules declared with `refines`). The node is a natural cleanup unit.
    case subtree
    /// Descendants inherit the classification unless a more specific rule matches them.
    case container
}

/// Where the "probable owner" shown to users comes from.
public enum OriginHint: Sendable, Hashable {
    case none
    case fixed(String)
    /// Derive from the matched node's name (bundle identifiers are translated to app names).
    case nodeName
    /// Derive from the path component at this index relative to the pattern anchor (0-based).
    case componentAfterAnchor(Int)
    /// Derive from the parent folder's name.
    case parentName
    /// Node name with a trailing build hash removed (Xcode DerivedData project folders).
    case nodeNameWithoutHashSuffix
}

/// Matching conditions. All specified conditions must hold.
public struct RuleMatch: Sendable, Hashable {
    /// Any of these patterns (empty = any location).
    public var paths: [PathPattern]
    public var kinds: KindFilter
    /// Lower-cased file extensions (without dot).
    public var extensions: Set<String>
    /// The parent folder must contain at least one of these markers.
    public var parentMarkers: ProjectMarkers
    /// The node itself must contain at least one of these markers (evaluated after listing).
    public var ownMarkers: ProjectMarkers
    public var minimumSize: Int64
    /// Patterns that veto a match.
    public var excluding: [PathPattern]

    public init(
        paths: [String] = [],
        kinds: KindFilter = .any,
        extensions: Set<String> = [],
        parentMarkers: ProjectMarkers = [],
        ownMarkers: ProjectMarkers = [],
        minimumSize: Int64 = 0,
        excluding: [String] = []
    ) {
        self.paths = paths.map(PathPattern.init)
        self.kinds = kinds
        self.extensions = extensions
        self.parentMarkers = parentMarkers
        self.ownMarkers = ownMarkers
        self.minimumSize = minimumSize
        self.excluding = excluding.map(PathPattern.init)
    }

    public var requiresOwnMarkers: Bool { !ownMarkers.isEmpty }
}

/// A deterministic, data-driven classification rule.
public struct ClassificationRule: Sendable, Hashable, Identifiable {
    public let id: String
    /// Higher priorities are evaluated first; the first match wins.
    public let priority: Int
    public let match: RuleMatch
    public let category: FileCategory
    /// Hierarchical label, e.g. ["Developer Artifacts", "Xcode DerivedData"].
    public let categoryPath: [String]
    public let safety: SafetyLevel
    /// Base confidence contribution (0...1).
    public let confidence: Double
    /// Sentence(s) explaining the classification. Placeholders: `{name}`, `{origin}`, `{parent}`.
    public let explanationTemplate: String
    public let action: RecommendedAction
    public let origin: OriginHint
    public let scope: RuleScope
    /// Content is normally regenerated or re-downloaded automatically.
    public let reproducible: Bool
    /// Maintained by a package manager (tools may keep test fixtures with key-like names inside).
    public let packageManaged: Bool
    /// Stage 2 may upgrade `lowRisk` to `safe` when nothing changed for this many days.
    public let safeWhenUnmodifiedForDays: Int?
    /// Modifications within this many days mark the item as actively used.
    public let activeWithinDays: Int
    /// Bundle identifiers of apps that own this data (used for installed/running checks).
    public let ownerBundleIdentifiers: [String]
    /// Evidence statements that always accompany a match.
    public let evidence: [String]
    /// When set, this rule is only evaluated inside a subtree claimed by the rule with this identifier.
    public let refines: String?
    /// Marks broad location/extension fallbacks.
    public let isFallback: Bool
    /// Suggest matching children (e.g. each DerivedData project) instead of this node as a whole.
    public let prefersChildrenAsCandidates: Bool

    public init(
        id: String,
        priority: Int,
        match: RuleMatch,
        category: FileCategory,
        categoryPath: [String]? = nil,
        safety: SafetyLevel,
        confidence: Double,
        explanation: String,
        action: RecommendedAction,
        origin: OriginHint = .none,
        scope: RuleScope = .item,
        reproducible: Bool = false,
        packageManaged: Bool = false,
        safeWhenUnmodifiedForDays: Int? = nil,
        activeWithinDays: Int = 2,
        ownerBundleIdentifiers: [String] = [],
        evidence: [String] = [],
        refines: String? = nil,
        isFallback: Bool = false,
        prefersChildrenAsCandidates: Bool = false
    ) {
        self.id = id
        self.priority = priority
        self.match = match
        self.category = category
        self.categoryPath = categoryPath ?? [category.title]
        self.safety = safety
        self.confidence = confidence
        self.explanationTemplate = explanation
        self.action = action.clamped(to: safety)
        self.origin = origin
        self.scope = scope
        self.reproducible = reproducible
        self.packageManaged = packageManaged
        self.safeWhenUnmodifiedForDays = safeWhenUnmodifiedForDays
        self.activeWithinDays = activeWithinDays
        self.ownerBundleIdentifiers = ownerBundleIdentifiers
        self.evidence = evidence
        self.refines = refines
        self.isFallback = isFallback
        self.prefersChildrenAsCandidates = prefersChildrenAsCandidates
    }

    /// Whether some direct child of a directory could match this rule's location patterns.
    public func couldMatchChild(of location: ClassificationLocation) -> Bool {
        guard !match.paths.isEmpty else { return true }
        return match.paths.contains { $0.couldMatchChild(ofComponents: location.components, homeComponentCount: location.homeComponentCount) }
    }

    /// Evaluates the rule's matching conditions.
    public func matches(_ context: ClassificationContext) -> Bool {
        guard match.kinds.allows(context.kind) else { return false }
        if !match.extensions.isEmpty {
            guard context.kind == .file || context.kind == .package, match.extensions.contains(context.fileExtension) else { return false }
        }
        if match.minimumSize > 0 && context.allocatedSize < match.minimumSize && context.logicalSize < match.minimumSize {
            return false
        }
        if !match.parentMarkers.isEmpty && context.parentMarkers.intersection(match.parentMarkers).isEmpty {
            return false
        }
        if !match.ownMarkers.isEmpty {
            guard let own = context.ownMarkers, !own.intersection(match.ownMarkers).isEmpty else { return false }
        }
        if !match.paths.isEmpty {
            guard match.paths.contains(where: { $0.matches(components: context.components, homeComponentCount: context.homeComponentCount) }) else {
                return false
            }
        }
        if match.excluding.contains(where: { $0.matches(components: context.components, homeComponentCount: context.homeComponentCount) }) {
            return false
        }
        return true
    }
}
