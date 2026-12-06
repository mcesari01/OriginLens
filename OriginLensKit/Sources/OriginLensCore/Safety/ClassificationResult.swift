import Foundation

/// A single piece of evidence that contributed to a classification.
public struct Evidence: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case location
        case pathPattern
        case fileExtension
        case typeIdentifier
        case bundleIdentifier
        case owner
        case modificationAge
        case accessAge
        case activity
        case size
        case packageStructure
        case extendedAttribute
        case siblingMarker
        case reproducibility
        case protection
        case symbolicLink
        case hardLink
        case installedApplication
        case runningApplication
        case heuristic
        case provider
        /// A curated knowledge entry matched this item.
        case knowledgeBase
        /// The user told OriginLens whether an explanation like this one was right.
        case userFeedback
    }

    public let kind: Kind
    /// Human-readable description of what was observed.
    public let summary: String
    /// Positive values increase confidence in the category; negative values reduce it.
    public let confidenceImpact: Double
    /// Positive values make removal riskier; negative values make it less risky.
    public let riskImpact: Double

    public init(kind: Kind, summary: String, confidenceImpact: Double = 0, riskImpact: Double = 0) {
        self.kind = kind
        self.summary = summary
        self.confidenceImpact = confidenceImpact
        self.riskImpact = riskImpact
    }

    public var id: String { "\(kind.rawValue)|\(summary)" }

    public var symbolName: String {
        switch kind {
        case .location, .pathPattern: "folder"
        case .fileExtension, .typeIdentifier: "doc"
        case .bundleIdentifier, .owner, .installedApplication: "app"
        case .runningApplication: "app.badge.checkmark"
        case .modificationAge, .accessAge: "clock"
        case .activity: "waveform.path.ecg"
        case .size: "externaldrive"
        case .packageStructure: "shippingbox"
        case .extendedAttribute: "tag"
        case .siblingMarker: "square.stack.3d.up"
        case .reproducibility: "arrow.clockwise"
        case .protection: "lock.shield"
        case .symbolicLink: "link"
        case .hardLink: "link.badge.plus"
        case .heuristic: "lightbulb"
        case .provider: "cpu"
        case .knowledgeBase: "books.vertical"
        case .userFeedback: "hand.thumbsup"
        }
    }
}

/// The complete, explainable outcome of classifying one file or folder.
public struct ClassificationResult: Codable, Sendable, Hashable {
    public let category: FileCategory
    /// Hierarchical label, e.g. ["Developer Artifacts", "Xcode DerivedData", "Build Products"].
    public let categoryPath: [String]
    public let safetyLevel: SafetyLevel
    /// 0...1 — how sure OriginLens is about *what the item is*.
    public let confidence: Double
    /// 0...1 — how likely removal is to cause data loss or problems.
    public let riskScore: Double
    public let explanation: String
    public let evidence: [Evidence]
    public let recommendedAction: RecommendedAction
    /// Probable owner, e.g. "Safari" or "Xcode".
    public let origin: String?
    /// Identifier of the rule (or policy) that produced the result. Always present:
    /// rule identifiers (e.g. `cache.safari`), `policy.<reason>` or `heuristic.unknown`.
    public let ruleIdentifier: String
    /// Whether the content can normally be regenerated or re-downloaded.
    public let isReproducible: Bool
    /// Which provider produced the result ("heuristic", "local-ml", ...).
    public let providerIdentifier: String
    /// Recent modifications suggest the item is in use right now.
    public let appearsActivelyUsed: Bool

    // MARK: Community knowledge

    /// Sources behind the explanation, strongest evidence first. Empty when only built-in rules were used.
    public let sourceReferences: [SourceReference]
    /// The knowledge entry that best describes this item, when one matched.
    public let knowledgeEntryID: UUID?
    /// Strength of the evidence behind the explanation. `modelInference` means "OriginLens's own rules, no source cited".
    public let evidenceTier: EvidenceTier
    /// When the knowledge behind the explanation was last verified by a curator.
    public let lastVerifiedAt: Date?
    /// Everything the knowledge layer contributed, for the "Why does OriginLens think this?" section.
    public let knowledge: KnowledgeAssessment?

    public init(
        category: FileCategory,
        categoryPath: [String]? = nil,
        safetyLevel: SafetyLevel,
        confidence: Double,
        riskScore: Double,
        explanation: String,
        evidence: [Evidence],
        recommendedAction: RecommendedAction,
        origin: String? = nil,
        ruleIdentifier: String,
        isReproducible: Bool = false,
        providerIdentifier: String = "heuristic",
        appearsActivelyUsed: Bool = false,
        sourceReferences: [SourceReference] = [],
        knowledgeEntryID: UUID? = nil,
        evidenceTier: EvidenceTier = .modelInference,
        lastVerifiedAt: Date? = nil,
        knowledge: KnowledgeAssessment? = nil
    ) {
        self.category = category
        self.categoryPath = categoryPath ?? [category.title]
        self.safetyLevel = safetyLevel
        self.confidence = confidence.clamped(to: 0...1)
        self.riskScore = riskScore.clamped(to: 0...1)
        self.explanation = explanation
        self.evidence = evidence
        // The action can never be more permissive than the safety level allows.
        self.recommendedAction = recommendedAction.clamped(to: safetyLevel)
        self.origin = origin
        self.ruleIdentifier = ruleIdentifier
        self.isReproducible = isReproducible
        self.providerIdentifier = providerIdentifier
        self.appearsActivelyUsed = appearsActivelyUsed
        self.sourceReferences = sourceReferences
        self.knowledgeEntryID = knowledgeEntryID
        self.evidenceTier = evidenceTier
        self.lastVerifiedAt = lastVerifiedAt
        self.knowledge = knowledge
    }

    /// Tolerant decoding: results written before the knowledge layer existed still decode.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        category = try container.decode(FileCategory.self, forKey: .category)
        categoryPath = try container.decodeIfPresent([String].self, forKey: .categoryPath) ?? [category.title]
        safetyLevel = try container.decode(SafetyLevel.self, forKey: .safetyLevel)
        confidence = try container.decode(Double.self, forKey: .confidence)
        riskScore = try container.decode(Double.self, forKey: .riskScore)
        explanation = try container.decode(String.self, forKey: .explanation)
        evidence = try container.decodeIfPresent([Evidence].self, forKey: .evidence) ?? []
        recommendedAction = try container.decode(RecommendedAction.self, forKey: .recommendedAction)
        origin = try container.decodeIfPresent(String.self, forKey: .origin)
        ruleIdentifier = try container.decode(String.self, forKey: .ruleIdentifier)
        isReproducible = try container.decodeIfPresent(Bool.self, forKey: .isReproducible) ?? false
        providerIdentifier = try container.decodeIfPresent(String.self, forKey: .providerIdentifier) ?? "heuristic"
        appearsActivelyUsed = try container.decodeIfPresent(Bool.self, forKey: .appearsActivelyUsed) ?? false
        sourceReferences = try container.decodeIfPresent([SourceReference].self, forKey: .sourceReferences) ?? []
        knowledgeEntryID = try container.decodeIfPresent(UUID.self, forKey: .knowledgeEntryID)
        evidenceTier = try container.decodeIfPresent(EvidenceTier.self, forKey: .evidenceTier) ?? .modelInference
        lastVerifiedAt = try container.decodeIfPresent(Date.self, forKey: .lastVerifiedAt)
        knowledge = try container.decodeIfPresent(KnowledgeAssessment.self, forKey: .knowledge)
    }

    /// Whether community reports contributed to this result. Such results always say so in the inspector.
    public var isCommunityInformed: Bool {
        knowledge?.isCommunityInformed ?? false
    }

    /// Whether the conclusion rests on community reports alone.
    public var isCommunityOnly: Bool {
        knowledge?.isCommunityOnly ?? false
    }

    public var confidenceBand: ConfidenceBand { ConfidenceBand(confidence) }
    public var riskBand: RiskBand { RiskBand(riskScore) }

    /// Plain-language explanation of the confidence value.
    public var confidenceDescription: String {
        let percent = Int((confidence * 100).rounded())
        switch confidenceBand {
        case .high:
            return L10n.format("confidence.high", "High confidence (%ld%%): the location and naming strongly indicate what this is.", percent)
        case .moderate:
            return L10n.format("confidence.moderate", "Moderate confidence (%ld%%): the evidence points one way, but is not conclusive.", percent)
        case .low:
            return L10n.format("confidence.low", "Low confidence (%ld%%): OriginLens is mostly guessing. Check it yourself.", percent)
        }
    }

    /// Plain-language explanation of the risk value.
    public var riskDescription: String {
        let percent = Int((riskScore * 100).rounded())
        switch riskBand {
        case .minimal:
            return L10n.format("risk.minimal", "Minimal risk (%ld%%): removing it is unlikely to lose anything you need.", percent)
        case .moderate:
            return L10n.format("risk.moderate", "Moderate risk (%ld%%): removing it may have side effects.", percent)
        case .elevated:
            return L10n.format("risk.elevated", "Elevated risk (%ld%%): this may hold data you care about.", percent)
        case .severe:
            return L10n.format("risk.severe", "Severe risk (%ld%%): removing it could break apps or lose data.", percent)
        }
    }

    /// Returns a copy with additional evidence and adjusted scores. Safety can only become stricter.
    public func adding(evidence extra: [Evidence], stricterSafety: SafetyLevel? = nil, note: String? = nil) -> ClassificationResult {
        guard !extra.isEmpty || stricterSafety != nil || note != nil else { return self }
        let newSafety = stricterSafety.map { safetyLevel.stricter($0) } ?? safetyLevel
        let confidenceDelta = extra.reduce(0) { $0 + $1.confidenceImpact }
        let riskDelta = extra.reduce(0) { $0 + $1.riskImpact }
        let text = note.map { explanation + " " + $0 } ?? explanation
        return ClassificationResult(
            category: category,
            categoryPath: categoryPath,
            safetyLevel: newSafety,
            confidence: confidence + confidenceDelta,
            riskScore: max(riskScore + riskDelta, newSafety.baseRisk * 0.9),
            explanation: text,
            evidence: evidence + extra,
            recommendedAction: recommendedAction,
            origin: origin,
            ruleIdentifier: ruleIdentifier,
            isReproducible: isReproducible,
            providerIdentifier: providerIdentifier,
            appearsActivelyUsed: appearsActivelyUsed,
            sourceReferences: sourceReferences,
            knowledgeEntryID: knowledgeEntryID,
            evidenceTier: evidenceTier,
            lastVerifiedAt: lastVerifiedAt,
            knowledge: knowledge
        )
    }
}

public enum ConfidenceBand: String, Sendable, Codable {
    case low, moderate, high

    public init(_ value: Double) {
        switch value {
        case ..<0.45: self = .low
        case ..<0.75: self = .moderate
        default: self = .high
        }
    }
}

public enum RiskBand: String, Sendable, Codable {
    case minimal, moderate, elevated, severe

    public init(_ value: Double) {
        switch value {
        case ..<0.25: self = .minimal
        case ..<0.55: self = .moderate
        case ..<0.8: self = .elevated
        default: self = .severe
        }
    }
}

extension Comparable {
    public func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
