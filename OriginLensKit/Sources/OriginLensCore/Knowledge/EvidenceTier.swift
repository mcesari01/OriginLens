import Foundation

/// How strong the evidence behind a statement about a file is.
///
/// The cases are listed in priority order. When several sources describe the same location,
/// OriginLens prefers Apple and operating-system documentation, then the documentation of the
/// application or tool that owns the data, then open-source project documentation or a maintainer's
/// statement, then several independent community reports that agree, then a single community report.
/// `modelInference` is the weakest: OriginLens reached the conclusion with its own rules or models
/// and no external source is cited.
public enum EvidenceTier: String, Codable, Sendable, CaseIterable, Hashable {
    /// Apple or operating-system documentation.
    case officialDocumentation
    /// Documentation published by the owner of the application or tool.
    case vendorDocumentation
    /// Open-source project documentation, or a statement by its maintainers.
    case openSourceDocumentation
    /// Several independent community sources that agree.
    case communityConsensus
    /// A single community source.
    case singleCommunityReport
    /// OriginLens's own inference. No external source is cited.
    case modelInference

    /// 1 is the strongest tier. Used to sort sources and to pick the tier of a result.
    public var priority: Int {
        switch self {
        case .officialDocumentation: 1
        case .vendorDocumentation: 2
        case .openSourceDocumentation: 3
        case .communityConsensus: 4
        case .singleCommunityReport: 5
        case .modelInference: 6
        }
    }

    /// Documentation written by the people who make the software.
    public var isDocumentation: Bool {
        switch self {
        case .officialDocumentation, .vendorDocumentation, .openSourceDocumentation: true
        case .communityConsensus, .singleCommunityReport, .modelInference: false
        }
    }

    /// Reports written by users rather than by the owner of the software.
    public var isCommunity: Bool {
        switch self {
        case .communityConsensus, .singleCommunityReport: true
        default: false
        }
    }

    /// The most permissive safety level a knowledge entry backed by this tier may declare.
    ///
    /// Community reports and model inference can never support anything below "Review required";
    /// that limit is enforced when a pack is validated *and* again when a result is assembled.
    public var maximumDeclarableSafety: SafetyLevel {
        isDocumentation ? .safe : .reviewRequired
    }

    /// Weight used when knowledge influences confidence (never safety).
    public var confidenceWeight: Double {
        switch self {
        case .officialDocumentation: 1.0
        case .vendorDocumentation: 0.95
        case .openSourceDocumentation: 0.9
        case .communityConsensus: 0.7
        case .singleCommunityReport: 0.5
        case .modelInference: 0.3
        }
    }

    public var title: String {
        switch self {
        case .officialDocumentation: L10n.string("evidenceTier.official.title", "Apple or system documentation")
        case .vendorDocumentation: L10n.string("evidenceTier.vendor.title", "Developer documentation")
        case .openSourceDocumentation: L10n.string("evidenceTier.openSource.title", "Open-source project documentation")
        case .communityConsensus: L10n.string("evidenceTier.consensus.title", "Several community reports")
        case .singleCommunityReport: L10n.string("evidenceTier.single.title", "One community report")
        case .modelInference: L10n.string("evidenceTier.inference.title", "OriginLens inference — no source cited")
        }
    }

    /// Short label for badges.
    public var shortTitle: String {
        switch self {
        case .officialDocumentation: L10n.string("evidenceTier.official.short", "Apple docs")
        case .vendorDocumentation: L10n.string("evidenceTier.vendor.short", "Vendor docs")
        case .openSourceDocumentation: L10n.string("evidenceTier.openSource.short", "Project docs")
        case .communityConsensus: L10n.string("evidenceTier.consensus.short", "Community")
        case .singleCommunityReport: L10n.string("evidenceTier.single.short", "Single report")
        case .modelInference: L10n.string("evidenceTier.inference.short", "Inferred")
        }
    }

    public var summary: String {
        switch self {
        case .officialDocumentation:
            L10n.string("evidenceTier.official.summary", "From Apple's documentation.")
        case .vendorDocumentation:
            L10n.string("evidenceTier.vendor.summary", "From the app maker's own documentation.")
        case .openSourceDocumentation:
            L10n.string("evidenceTier.openSource.summary", "From the project's own documentation.")
        case .communityConsensus:
            L10n.string("evidenceTier.consensus.summary", "Several independent discussions agree. Not confirmed by official documentation.")
        case .singleCommunityReport:
            L10n.string("evidenceTier.single.summary", "One community discussion only. Not confirmed by official documentation.")
        case .modelInference:
            L10n.string("evidenceTier.inference.summary", "OriginLens worked this out from its own rules.")
        }
    }

    /// SF Symbol shown next to the tier, so quality is never communicated by color alone.
    public var symbolName: String {
        switch self {
        case .officialDocumentation: "checkmark.seal"
        case .vendorDocumentation: "building.2"
        case .openSourceDocumentation: "chevron.left.forwardslash.chevron.right"
        case .communityConsensus: "person.2"
        case .singleCommunityReport: "person"
        case .modelInference: "lightbulb"
        }
    }

    /// The stronger of two tiers.
    public func stronger(_ other: EvidenceTier) -> EvidenceTier {
        priority <= other.priority ? self : other
    }

    /// The strongest tier of a collection, or `nil` when it is empty.
    public static func strongest(_ tiers: some Sequence<EvidenceTier>) -> EvidenceTier? {
        tiers.min { $0.priority < $1.priority }
    }
}
