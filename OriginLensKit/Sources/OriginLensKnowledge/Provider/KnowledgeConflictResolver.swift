import Foundation
import OriginLensClassification
import OriginLensCore

/// Finds disagreements and decides how cautious OriginLens has to be because of them.
///
/// The rules (also written down in `docs/KNOWLEDGE_LAYER.md`):
/// 1. Disagreements are always displayed, never resolved silently.
/// 2. Knowledge may make a result stricter. It can never make one more permissive.
/// 3. A restriction that rests on community reports, on a stale entry, or on an entry that was not
///    verified for the versions in use, is treated as a *reported concern*: it can push the result up
///    to "Unknown", but it cannot claim "High risk" by itself.
/// 4. When entries disagree about what something is, the result is "Unknown — review required".
public enum KnowledgeConflictResolver {
    enum Disposability {
        case disposable
        case review
        case important
    }

    static func disposability(of level: SafetyLevel) -> Disposability {
        switch level {
        case .safe, .lowRisk: .disposable
        case .reviewRequired, .unknown: .review
        case .highRisk, .protected: .important
        }
    }

    /// What an entry claims the location *is*. This is about the content, not about how permissive the
    /// entry is allowed to be: community entries always stop at "Review required", yet they can still
    /// claim that a folder is a rebuildable cache.
    static func disposability(of match: KnowledgeAssessment.Match) -> Disposability {
        if match.entry.maximumRecommendedSafetyLevel >= .highRisk { return .important }
        switch match.entry.contentKind {
        case .cache, .temporaryData, .generatedOutput, .logs: return .disposable
        case .applicationSupport, .mixed: return .review
        case .settings, .userData: return .important
        }
    }

    public static func conflicts(
        for matches: [KnowledgeAssessment.Match],
        baseline: ClassificationResult?,
        context: ClassificationContext,
        userFeedback: ClassificationFeedback?
    ) -> [KnowledgeAssessment.Conflict] {
        var conflicts: [KnowledgeAssessment.Conflict] = []

        let disposableClaims = matches.filter { disposability(of: $0) == .disposable }
        let importantClaims = matches.filter { disposability(of: $0) == .important }

        if !disposableClaims.isEmpty, !importantClaims.isEmpty {
            conflicts.append(.init(
                kind: .betweenEntries,
                summary: L10n.string(
                    "knowledge.conflict.entries.summary",
                    "OriginLens has sources that disagree about this location: some describe it as regenerable, others as data you would miss."
                ),
                claims: (importantClaims + disposableClaims).map(claimText)
            ))
        }

        for match in matches where match.entry.status == .disputed {
            conflicts.append(.init(
                kind: .disputedEntry,
                summary: L10n.format(
                    "knowledge.conflict.disputed.summary",
                    "The entry “%@” is marked as disputed: its sources do not agree with each other.",
                    match.entry.title
                ),
                claims: [claimText(match)]
            ))
        }

        if let baseline, disposability(of: baseline.safetyLevel) == .disposable, let strictest = importantClaims.first {
            conflicts.append(.init(
                kind: .withBuiltInRule,
                summary: L10n.format(
                    "knowledge.conflict.rule.summary",
                    "OriginLens's own rule treats this as removable, but %@ describes it as something you would miss.",
                    strictest.entry.sources.first?.publisher ?? strictest.tier.title
                ),
                claims: [
                    L10n.format(
                        "knowledge.conflict.rule.claim", "OriginLens rule %@: %@", baseline.ruleIdentifier, baseline.explanation
                    ),
                    claimText(strictest),
                ]
            ))
        }

        for match in matches where !match.unmetRequirements.isEmpty && match.entry.contentKind.isDisposableByNature {
            conflicts.append(.init(
                kind: .withLocalEvidence,
                summary: L10n.format(
                    "knowledge.conflict.local.summary",
                    "What is actually inside this item does not match the description of “%@”.",
                    match.entry.title
                ),
                claims: [claimText(match)] + match.unmetRequirements.map(\.failureSummary)
            ))
        }

        if let userFeedback, userFeedback.verdict == .inaccurate {
            conflicts.append(.init(
                kind: .withUserFeedback,
                summary: L10n.format(
                    "knowledge.conflict.feedback.summary",
                    "You reported an explanation like this one as wrong on %@, so OriginLens asks you to review it.",
                    userFeedback.createdAt.formatted(date: .abbreviated, time: .omitted)
                ),
                claims: []
            ))
        }

        return conflicts
    }

    static func claimText(_ match: KnowledgeAssessment.Match) -> String {
        let publishers = match.entry.sources.map(\.publisher).uniqued().joined(separator: ", ")
        return L10n.format(
            "knowledge.conflict.claim", "%@ (%@): %@",
            publishers.isEmpty ? match.tier.title : publishers, match.tier.shortTitle, match.entry.purposeSummary
        )
    }

    /// How careful the knowledge layer says OriginLens has to be. Never used to loosen a result:
    /// the caller combines it with the rule's own level and keeps the stricter one.
    ///
    /// A restriction comes from what the entry says the location *holds* (settings and user data are
    /// never disposable, mixed folders always need review), from local evidence that contradicts the
    /// entry, or from a disagreement. An entry's `maximumRecommendedSafetyLevel` is a ceiling on what
    /// knowledge may support on its own — it is not used to override a stricter or more permissive rule.
    public static func safetyCeiling(for assessment: KnowledgeAssessment, baseline: ClassificationResult) -> SafetyLevel {
        var ceiling = SafetyLevel.safe

        for match in assessment.matches {
            var level = SafetyLevel.safe
            if !match.entry.contentKind.isDisposableByNature {
                // Settings, user data and mixed folders are never disposable, whatever a rule says.
                level = match.entry.contentKind.maximumDeclarableSafety
            }
            if !match.unmetRequirements.isEmpty, match.entry.contentKind.isDisposableByNature {
                // What is inside does not match the description, so the description cannot be relied on.
                level = level.stricter(.reviewRequired)
            }
            if match.entry.status == .disputed {
                level = level.stricter(.reviewRequired)
            }
            let outOfDate = match.isStale
                || match.macOSApplicability == .notVerifiedForThisVersion
                || match.applicationApplicability == .notVerifiedForThisVersion
            if level > baseline.safetyLevel, !match.tier.isDocumentation || outOfDate {
                // A concern reported by the community, or by knowledge that may be out of date, is
                // enough to ask for review — not enough to declare the item high risk by itself.
                level = min(level, .unknown)
            }
            ceiling = ceiling.stricter(level)
        }

        for conflict in assessment.conflicts {
            switch conflict.kind {
            case .betweenEntries, .withBuiltInRule:
                ceiling = ceiling.stricter(.unknown)
            case .disputedEntry, .withLocalEvidence, .withUserFeedback:
                ceiling = ceiling.stricter(.reviewRequired)
            }
        }
        return ceiling
    }
}

/// How knowledge changes how sure OriginLens says it is. Knowledge never changes safety here.
public enum KnowledgeConfidence {
    public static func combine(baseline: Double, assessment: KnowledgeAssessment, recognizesUnknownItem: Bool) -> Double {
        guard let primary = assessment.primaryMatch else { return baseline }
        var weight = primary.tier.confidenceWeight * primary.entry.confidence
        if primary.isStale { weight *= 0.7 }
        switch (primary.macOSApplicability, primary.applicationApplicability) {
        case (.notVerifiedForThisVersion, _), (_, .notVerifiedForThisVersion): weight *= 0.6
        case (.versionUnknown, _), (_, .versionUnknown): weight *= 0.9
        default: break
        }
        if !primary.unmetRequirements.isEmpty { weight *= 0.7 }

        var confidence = recognizesUnknownItem
            ? 0.2 + 0.55 * weight
            : baseline + (1 - baseline) * weight * 0.4
        if assessment.hasConflicts { confidence *= 0.6 }
        if assessment.isCommunityOnly, recognizesUnknownItem { confidence = min(confidence, 0.7) }
        return confidence.clamped(to: 0.05...0.95)
    }
}
