import Foundation
import OriginLensClassification
import OriginLensCore

/// Writes the plain-language part of "Why does OriginLens think this?".
///
/// Everything here is assembled from structured fields of the knowledge entries — never from copied
/// text — and community-based statements are always labelled as such.
public enum KnowledgeExplanationBuilder {
    /// Shown whenever a conclusion rests on community reports alone.
    public static var communityOnlyNotice: String {
        L10n.string(
            "knowledge.communityOnly",
            "This conclusion is based mainly on community reports and has not been confirmed by official documentation. Review before removing."
        )
    }

    public static func headline(
        for matches: [KnowledgeAssessment.Match],
        conflicts: [KnowledgeAssessment.Conflict],
        context: ClassificationContext
    ) -> String {
        guard let primary = matches.first else {
            return L10n.string(
                "knowledge.headline.none",
                "No knowledge entry describes this location, so the explanation comes from OriginLens's built-in rules alone."
            )
        }
        var sentences: [String] = []
        let itemWord = context.kind.isContainer
            ? L10n.string("knowledge.item.folder", "folder")
            : L10n.string("knowledge.item.file", "file")
        if let ancestor = primary.matchedAncestorPath {
            sentences.append(L10n.format(
                "knowledge.headline.inside", "This %@ is inside “%@”, which matches the known pattern %@.",
                itemWord, (ancestor as NSString).lastPathComponent, primary.entry.title
            ))
        } else {
            sentences.append(L10n.format(
                "knowledge.headline.match", "This %@ matches a known %@ pattern.", itemWord, primary.entry.title
            ))
        }

        let documentation = primary.entry.documentationSources
        if !documentation.isEmpty {
            let publishers = documentation.map(\.publisher).uniqued().joined(separator: ", ")
            sentences.append(L10n.format(
                "knowledge.headline.documented", "%@ documentation describes it: %@",
                publishers, primary.entry.purposeSummary
            ))
            let communityCount = primary.independentCommunitySourceCount
            if communityCount > 0 {
                sentences.append(L10n.format(
                    "knowledge.headline.communityAlso", "%ld community discussion(s) in the knowledge base agree.", communityCount
                ))
            }
        } else {
            sentences.append(L10n.format(
                "knowledge.headline.community", "%ld community discussion(s) report: %@",
                max(1, primary.independentCommunitySourceCount), primary.entry.purposeSummary
            ))
        }

        if !conflicts.isEmpty {
            sentences.append(L10n.string(
                "knowledge.headline.conflict",
                "Not every source agrees, so OriginLens lowers its confidence and asks you to decide."
            ))
        }
        return sentences.joined(separator: " ")
    }

    public static func uncertainty(
        for matches: [KnowledgeAssessment.Match],
        conflicts: [KnowledgeAssessment.Conflict],
        isCommunityOnly: Bool
    ) -> String {
        var sentences: [String] = []
        if !conflicts.isEmpty {
            sentences.append(L10n.string(
                "knowledge.uncertainty.conflict",
                "Sources disagree, so OriginLens asks you to review this one rather than choosing a side."
            ))
        }
        if isCommunityOnly {
            sentences.append(communityOnlyNotice)
        } else if matches.contains(where: { !$0.entry.documentationSources.isEmpty }) {
            sentences.append(L10n.string(
                "knowledge.uncertainty.documented",
                "Documentation describes the folder, not every file inside it. Check anything you are unsure about."
            ))
        }
        if let stale = matches.first(where: \.isStale) {
            sentences.append(L10n.format(
                "knowledge.uncertainty.stale",
                "This information was last verified %ld days ago; apps change where they store things, so treat it as a starting point.",
                stale.daysSinceVerification
            ))
        }
        for match in matches.prefix(2) {
            if let note = match.macOSApplicability.note { sentences.append(note) }
            if let note = match.applicationApplicability.note { sentences.append(note) }
        }
        if matches.isEmpty {
            sentences.append(L10n.string(
                "knowledge.uncertainty.noEntry",
                "OriginLens has no curated knowledge about this location. It is going by its built-in rules and by what it can see on disk, so review it yourself."
            ))
        }
        return sentences.joined(separator: " ")
    }

    public static func notes(
        for matches: [KnowledgeAssessment.Match],
        baseline: ClassificationResult?,
        userFeedback: ClassificationFeedback?
    ) -> [String] {
        var notes: [String] = []
        if let baseline, KnowledgeConflictResolver.disposability(of: baseline.safetyLevel) == .important,
           matches.contains(where: { KnowledgeConflictResolver.disposability(of: $0) == .disposable }) {
            notes.append(L10n.string(
                "knowledge.note.ruleStricter",
                "Sources describe this as regenerable, but OriginLens keeps its own stricter assessment for this location."
            ))
        }
        if let userFeedback, userFeedback.verdict == .accurate {
            notes.append(L10n.format(
                "knowledge.note.feedbackAccurate",
                "You confirmed an explanation like this one on %@. Your feedback stays on this Mac.",
                userFeedback.createdAt.formatted(date: .abbreviated, time: .omitted)
            ))
        }
        for match in matches where match.entry.appliesToDescendants && match.matchedAncestorPath != nil {
            notes.append(L10n.format(
                "knowledge.note.inherited",
                "This description comes from the folder “%@” that contains it.",
                ((match.matchedAncestorPath ?? "") as NSString).lastPathComponent
            ))
        }
        return notes
    }
}
