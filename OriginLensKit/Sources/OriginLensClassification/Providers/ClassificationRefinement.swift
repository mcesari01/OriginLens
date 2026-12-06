import Foundation
import OriginLensCore

/// A provider that adds information to an already-decided result instead of producing its own.
///
/// The community knowledge layer works this way: the deterministic rules stay the authoritative
/// safety layer, and a refiner may explain, cite sources, lower confidence or ask for review.
/// Whatever a refiner returns is passed through `SafetyGuard.constrainRefinement` before it is used,
/// so a faulty or malicious refiner can never make an item look safer than the rules decided.
public protocol ClassificationRefiner: Sendable {
    var identifier: String { get }

    func refine(
        _ baseline: ClassificationResult,
        context: ClassificationContext,
        inventory: (any ApplicationInventory)?,
        now: Date
    ) -> ClassificationResult
}

extension SafetyGuard {
    /// Re-applies OriginLens's safety invariants to a refined result.
    ///
    /// - protected items stay protected and keep their rule identifier;
    /// - safety can only become stricter, except that an item the rules did not recognize
    ///   (`unknown`) may become `reviewRequired` once the knowledge base names it;
    /// - the recommended action never becomes more permissive;
    /// - risk never decreases, and conflicting evidence never increases confidence;
    /// - baseline evidence is always preserved.
    public static func constrainRefinement(
        baseline: ClassificationResult,
        refined: ClassificationResult,
        allowCategoryChange: Bool = false
    ) -> ClassificationResult {
        let evidence = mergedEvidence(baseline: baseline, refined: refined)

        if baseline.safetyLevel == .protected {
            // Knowledge may add context to a protected item, and nothing else.
            return ClassificationResult(
                category: baseline.category,
                categoryPath: baseline.categoryPath,
                safetyLevel: .protected,
                confidence: baseline.confidence,
                riskScore: max(baseline.riskScore, refined.riskScore),
                explanation: baseline.explanation,
                evidence: evidence,
                recommendedAction: .protected,
                origin: baseline.origin,
                ruleIdentifier: baseline.ruleIdentifier,
                isReproducible: false,
                providerIdentifier: baseline.providerIdentifier,
                appearsActivelyUsed: baseline.appearsActivelyUsed,
                sourceReferences: refined.sourceReferences,
                knowledgeEntryID: refined.knowledgeEntryID,
                evidenceTier: refined.evidenceTier,
                lastVerifiedAt: refined.lastVerifiedAt,
                knowledge: refined.knowledge
            )
        }

        // Unknown items may be named, but never become more permissive than "Review required".
        let floor: SafetyLevel = baseline.safetyLevel == .unknown ? .reviewRequired : baseline.safetyLevel
        let safety = refined.safetyLevel.stricter(floor)

        let actionCeiling = baseline.safetyLevel == .unknown
            ? RecommendedAction.review
            : baseline.recommendedAction
        let action = refined.recommendedAction.permissiveness < actionCeiling.permissiveness
            ? refined.recommendedAction
            : actionCeiling

        var confidence = refined.confidence
        if refined.knowledge?.hasConflicts == true {
            // Disagreement can only reduce how sure OriginLens claims to be.
            confidence = min(confidence, baseline.confidence)
        }
        if refined.knowledge?.isCommunityOnly == true, refined.knowledge?.recognizedUnknownItem == true {
            // Community reports alone never justify high confidence about what something is.
            confidence = min(confidence, 0.7)
        }

        let category = allowCategoryChange || baseline.category == .unknown ? refined.category : baseline.category
        let categoryPath = category == refined.category ? refined.categoryPath : baseline.categoryPath
        let reproducible = baseline.isReproducible || (refined.isReproducible && safety >= .reviewRequired)

        return ClassificationResult(
            category: category,
            categoryPath: categoryPath,
            safetyLevel: safety,
            confidence: confidence,
            riskScore: max(baseline.riskScore, refined.riskScore),
            explanation: refined.explanation.isEmpty ? baseline.explanation : refined.explanation,
            evidence: evidence,
            recommendedAction: action,
            origin: refined.origin ?? baseline.origin,
            ruleIdentifier: baseline.ruleIdentifier,
            isReproducible: reproducible,
            providerIdentifier: baseline.providerIdentifier,
            appearsActivelyUsed: baseline.appearsActivelyUsed || refined.appearsActivelyUsed,
            sourceReferences: refined.sourceReferences,
            knowledgeEntryID: refined.knowledgeEntryID,
            evidenceTier: refined.evidenceTier,
            lastVerifiedAt: refined.lastVerifiedAt,
            knowledge: refined.knowledge
        )
    }

    /// Baseline evidence always survives; the refiner's own evidence is appended in order.
    static func mergedEvidence(baseline: ClassificationResult, refined: ClassificationResult) -> [Evidence] {
        var seen = Set(baseline.evidence.map(\.id))
        var evidence = baseline.evidence
        for item in refined.evidence where seen.insert(item.id).inserted {
            evidence.append(item)
        }
        return evidence
    }
}
