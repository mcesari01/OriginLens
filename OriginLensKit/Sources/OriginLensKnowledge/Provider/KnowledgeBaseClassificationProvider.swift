import Foundation
import OriginLensClassification
import OriginLensCore

/// Adds curated, source-backed knowledge to a classification the deterministic rules already made.
///
/// What it may do:
/// - name an item the rules did not recognize (never below "Review required");
/// - explain what created something, what it is for and when removing it is riskier;
/// - cite the sources behind that explanation;
/// - raise or lower confidence;
/// - ask for review, or make the recommendation stricter.
///
/// What it may never do:
/// - touch a protected path;
/// - make anything more permissive than the rule decided;
/// - produce "safe to delete" on its own, or authorize a deletion;
/// - reach the network. Everything here is local, and the pack is a file.
public final class KnowledgeBaseClassificationProvider: ClassificationProvider, ClassificationRefiner {
    public let identifier = "knowledge-base"
    public let base: KnowledgeBase
    public let feedback: FeedbackSnapshot
    /// macOS version used to check whether an entry was verified for this system.
    public let systemVersion: String
    private let redactor: PathRedactor

    public init(
        base: KnowledgeBase,
        feedback: FeedbackSnapshot = .empty,
        systemVersion: String = KnowledgeBaseClassificationProvider.currentSystemVersion(),
        homeDirectory: String = SystemPaths.realHomeDirectory.path
    ) {
        self.base = base
        self.feedback = feedback
        self.systemVersion = systemVersion
        redactor = PathRedactor(homeDirectory: homeDirectory, knownNames: base.pack.entries.compactMap(\.creator))
    }

    public static func currentSystemVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    // MARK: ClassificationProvider

    /// Standalone view of an item, used when the coordinator asks every provider in turn.
    /// It never goes below "Review required", because knowledge alone never authorizes removal.
    public func classify(_ context: ClassificationContext) async throws -> ClassificationResult {
        let now = Date()
        guard let assessment = assess(context: context, baseline: nil, inventory: nil, now: now),
              let primary = assessment.primaryMatch else {
            throw ClassificationProviderError.unavailable(
                L10n.string("knowledge.provider.noMatch", "No knowledge entry describes this location.")
            )
        }
        let entry = primary.entry
        let safety = entry.supportedSafetyCeiling.stricter(.reviewRequired)
        return ClassificationResult(
            category: entry.category,
            categoryPath: [entry.category.title, entry.title],
            safetyLevel: safety,
            confidence: min(0.7, entry.confidence * primary.tier.confidenceWeight),
            riskScore: safety.baseRisk,
            explanation: entry.purposeSummary,
            evidence: evidence(for: assessment),
            recommendedAction: .review,
            origin: entry.creator,
            ruleIdentifier: "knowledge.\(entry.id.uuidString.prefix(8))",
            isReproducible: entry.regenerability.isReproducible,
            providerIdentifier: identifier,
            sourceReferences: assessment.sources,
            knowledgeEntryID: entry.id,
            evidenceTier: assessment.tier,
            lastVerifiedAt: entry.lastVerifiedAt,
            knowledge: assessment
        )
    }

    // MARK: ClassificationRefiner

    public func refine(
        _ baseline: ClassificationResult,
        context: ClassificationContext,
        inventory: (any ApplicationInventory)?,
        now: Date
    ) -> ClassificationResult {
        guard let assessment = assess(context: context, baseline: baseline, inventory: inventory, now: now) else {
            return baseline
        }
        return apply(assessment, to: baseline, context: context)
    }

    // MARK: Assessment

    /// Everything the knowledge layer can say about this item, or `nil` when it has nothing to add.
    public func assess(
        context: ClassificationContext,
        baseline: ClassificationResult?,
        inventory: (any ApplicationInventory)?,
        now: Date
    ) -> KnowledgeAssessment? {
        let patternMatches = base.matches(for: context)
        let genericPattern = redactor.genericPattern(for: context.path)
        let userFeedback = feedback.feedback(forPattern: genericPattern)
        guard !patternMatches.isEmpty || userFeedback != nil else { return nil }

        var matches: [KnowledgeAssessment.Match] = []
        for (offset, patternMatch) in patternMatches.enumerated() {
            let entry = patternMatch.entry
            let applicationVersion = entry.applicationIdentifier.flatMap { inventory?.applicationVersion(bundleIdentifier: $0) }
            matches.append(
                KnowledgeAssessment.Match(
                    entry: entry,
                    tier: entry.evidenceTier,
                    independentSourceCount: entry.independentSourceCount,
                    independentCommunitySourceCount: entry.independentCommunitySourceCount,
                    daysSinceVerification: entry.daysSinceVerification(now: now),
                    isStale: entry.isStale(now: now),
                    macOSApplicability: applicability(of: systemVersion, patterns: entry.macOSVersions),
                    applicationApplicability: applicability(of: applicationVersion, patterns: entry.applicationVersions),
                    unmetRequirements: unmetRequirements(of: entry, context: context, inventory: inventory, now: now),
                    matchedAncestorPath: patternMatch.ancestorPath,
                    isPrimary: offset == 0
                )
            )
        }

        let conflicts = KnowledgeConflictResolver.conflicts(
            for: matches, baseline: baseline, context: context, userFeedback: userFeedback
        )
        let tier = EvidenceTier.strongest(matches.map(\.tier)) ?? .modelInference
        let isCommunityInformed = matches.contains { $0.entry.communitySources.isEmpty == false }
        let isCommunityOnly = !matches.isEmpty && matches.allSatisfy(\.isCommunityOnly)
        let notes = KnowledgeExplanationBuilder.notes(for: matches, baseline: baseline, userFeedback: userFeedback)
        let recognized = baseline.map { $0.category == .unknown || $0.ruleIdentifier == ClassificationEngine.unknownRuleIdentifier } ?? true

        return KnowledgeAssessment(
            packIdentifier: base.pack.identifier,
            packVersion: base.pack.version,
            matches: matches,
            conflicts: conflicts,
            tier: tier,
            isCommunityInformed: isCommunityInformed,
            isCommunityOnly: isCommunityOnly,
            headline: KnowledgeExplanationBuilder.headline(for: matches, conflicts: conflicts, context: context),
            uncertaintyExplanation: KnowledgeExplanationBuilder.uncertainty(
                for: matches, conflicts: conflicts, isCommunityOnly: isCommunityOnly
            ),
            notes: notes,
            tightenedSafety: false,
            recognizedUnknownItem: recognized && !matches.isEmpty
        )
    }

    /// Folds an assessment into a result. Safety only ever becomes stricter here; the guard in
    /// `SafetyGuard.constrainRefinement` checks that again before the result is used.
    func apply(_ assessment: KnowledgeAssessment, to baseline: ClassificationResult, context: ClassificationContext) -> ClassificationResult {
        let ceiling = KnowledgeConflictResolver.safetyCeiling(for: assessment, baseline: baseline)
        var safety = baseline.safetyLevel.stricter(ceiling)
        let recognizes = assessment.recognizedUnknownItem && assessment.primaryMatch != nil && !assessment.hasConflicts
        if recognizes, baseline.safetyLevel == .unknown, let primary = assessment.primaryMatch {
            // The item is no longer unknown. Knowledge alone never goes below "Review required",
            // and never below what its own evidence and the kind of content allow.
            safety = primary.entry.supportedSafetyCeiling.stricter(.reviewRequired).stricter(ceiling)
        }
        let tightened = safety > baseline.safetyLevel

        let confidence = KnowledgeConfidence.combine(
            baseline: baseline.confidence, assessment: assessment, recognizesUnknownItem: recognizes
        )
        var risk = max(baseline.riskScore, safety.baseRisk * 0.9)
        if assessment.hasConflicts { risk += 0.2 }
        if assessment.matches.contains(where: { $0.isStale || !$0.unmetRequirements.isEmpty }) { risk += 0.05 }

        let category = recognizes ? (assessment.primaryMatch?.entry.category ?? baseline.category) : baseline.category
        let categoryPath = recognizes
            ? [category.title, assessment.primaryMatch?.entry.title].compactMap { $0 }
            : baseline.categoryPath

        let finalAssessment = KnowledgeAssessment(
            packIdentifier: assessment.packIdentifier,
            packVersion: assessment.packVersion,
            matches: assessment.matches,
            conflicts: assessment.conflicts,
            tier: assessment.tier,
            isCommunityInformed: assessment.isCommunityInformed,
            isCommunityOnly: assessment.isCommunityOnly,
            headline: assessment.headline,
            uncertaintyExplanation: assessment.uncertaintyExplanation,
            notes: assessment.notes,
            tightenedSafety: tightened,
            recognizedUnknownItem: recognizes
        )

        var sentences = baseline.explanation.isEmpty ? [] : [baseline.explanation]
        if recognizes, let primary = assessment.primaryMatch {
            sentences.append(primary.entry.purposeSummary)
        }
        if tightened {
            sentences.append(L10n.string(
                "knowledge.explain.tightened",
                "OriginLens is being more careful than its own rule here because of what its sources say; review it before removing anything."
            ))
        }
        if assessment.isCommunityOnly {
            sentences.append(KnowledgeExplanationBuilder.communityOnlyNotice)
        }

        return ClassificationResult(
            category: category,
            categoryPath: categoryPath,
            safetyLevel: safety,
            confidence: confidence,
            riskScore: min(1, risk),
            explanation: sentences.joined(separator: " "),
            evidence: baseline.evidence + evidence(for: finalAssessment),
            recommendedAction: baseline.recommendedAction,
            origin: baseline.origin ?? assessment.primaryMatch?.entry.creator,
            ruleIdentifier: baseline.ruleIdentifier,
            isReproducible: baseline.isReproducible
                || (recognizes && assessment.primaryMatch?.entry.regenerability.isReproducible == true),
            providerIdentifier: baseline.providerIdentifier,
            appearsActivelyUsed: baseline.appearsActivelyUsed,
            sourceReferences: finalAssessment.sources,
            knowledgeEntryID: finalAssessment.primaryMatch?.entry.id,
            evidenceTier: finalAssessment.tier,
            lastVerifiedAt: finalAssessment.primaryMatch?.entry.lastVerifiedAt,
            knowledge: finalAssessment
        )
    }

    // MARK: Evidence

    func evidence(for assessment: KnowledgeAssessment) -> [Evidence] {
        var evidence: [Evidence] = []
        for match in assessment.matches {
            let entry = match.entry
            if let ancestor = match.matchedAncestorPath {
                evidence.append(Evidence(
                    kind: .knowledgeBase,
                    summary: L10n.format(
                        "knowledge.evidence.insideKnown", "Inside “%@”, which is known as %@.",
                        (ancestor as NSString).lastPathComponent, entry.title
                    )
                ))
            } else {
                evidence.append(Evidence(
                    kind: .knowledgeBase,
                    summary: L10n.format("knowledge.evidence.match", "Matches the known pattern “%@” (%@).", entry.title, entry.pattern)
                ))
            }
            evidence.append(Evidence(
                kind: .knowledgeBase,
                summary: L10n.format(
                    "knowledge.evidence.sources", "%@ — %ld independent source(s): %@.",
                    match.tier.title, match.independentSourceCount,
                    entry.sources.map(\.publisher).uniqued().joined(separator: ", ")
                )
            ))
            evidence.append(Evidence(
                kind: .knowledgeBase,
                summary: L10n.format("knowledge.evidence.verified", "Knowledge entry last verified %@.", entry.lastVerifiedAt.formatted(date: .abbreviated, time: .omitted))
            ))
            if match.isStale {
                evidence.append(Evidence(
                    kind: .knowledgeBase,
                    summary: L10n.format("knowledge.evidence.stale", "That was %ld days ago, so it may be out of date.", match.daysSinceVerification)
                ))
            }
            for note in [match.macOSApplicability.note, match.applicationApplicability.note].compactMap({ $0 }) {
                evidence.append(Evidence(kind: .knowledgeBase, summary: note))
            }
            for requirement in match.unmetRequirements {
                evidence.append(Evidence(kind: .knowledgeBase, summary: requirement.failureSummary))
            }
        }
        if assessment.isCommunityOnly {
            evidence.append(Evidence(kind: .knowledgeBase, summary: KnowledgeExplanationBuilder.communityOnlyNotice))
        }
        for conflict in assessment.conflicts {
            evidence.append(Evidence(
                kind: conflict.kind == .withUserFeedback ? .userFeedback : .knowledgeBase,
                summary: conflict.summary
            ))
        }
        return evidence
    }

    // MARK: Local checks

    func unmetRequirements(
        of entry: KnowledgeEntry,
        context: ClassificationContext,
        inventory: (any ApplicationInventory)?,
        now: Date
    ) -> [KnowledgeRequirement] {
        entry.requirements.filter { requirement in
            switch requirement.kind {
            case .ownerApplicationNotRunning:
                guard let identifier = entry.applicationIdentifier, let inventory else { return false }
                return inventory.isRunning(bundleIdentifier: identifier)
            case .unmodifiedForDays:
                guard let days = requirement.days, let latest = context.latestModification else { return false }
                return now.timeIntervalSince(latest) < Double(days) * 86_400
            case .noDatabaseFiles:
                return context.flags.contains(.containsDatabase)
            case .noSourceControl:
                return context.flags.contains(.containsSourceControl)
            case .noCredentialFiles:
                return context.flags.contains(.containsSensitiveItems)
            case .isDirectory:
                return !context.kind.isContainer
            }
        }
    }

    func applicability(of version: String?, patterns: [String]) -> KnowledgeAssessment.VersionApplicability {
        switch VersionRequirement.matches(version, patterns: patterns) {
        case .some(true): .applies
        case .some(false): .notVerifiedForThisVersion
        case .none: .versionUnknown
        }
    }
}

extension Sequence where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
