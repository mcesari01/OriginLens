import OriginLensCore
import OriginLensKnowledge
import SwiftUI

/// "Why does OriginLens think this?" — the evidence behind the explanation.
///
/// Shows what OriginLens saw on disk, what it knows about the location, how strong that knowledge is,
/// who says so, when it was last checked, where sources disagree, and what is still uncertain.
/// Official documentation and community reports are always distinguishable.
struct KnowledgeSection: View {
    @Environment(AppModel.self) private var model
    let classification: ClassificationResult
    let node: FileNode
    @State private var searchRequest: CommunitySearchRequest?
    @State private var feedbackSaved = false
    @State private var showAllEvidence = false

    private var knowledge: KnowledgeAssessment? { classification.knowledge }

    var body: some View {
        // Lives inside the inspector's “Why?” disclosure: the section no longer carries its own card or
        // title, and the longest lists open a level deeper.
        VStack(alignment: .leading, spacing: 10) {
            headline
            evidenceGroup(
                title: String(localized: "What we found here"),
                symbol: "internaldrive",
                evidence: classification.evidence.filter { Self.localKinds.contains($0.kind) }
            )
            evidenceGroup(
                title: String(localized: "Which app it belongs to"),
                symbol: "app.badge",
                evidence: classification.evidence.filter { Self.ownershipKinds.contains($0.kind) }
            )
            if let knowledge, let match = knowledge.primaryMatch {
                knowledgeEntry(match, assessment: knowledge)
            }
            if let knowledge, !knowledge.conflicts.isEmpty {
                conflicts(knowledge)
            }
            sources
            uncertainty
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("knowledgeSection")
        .sheet(item: $searchRequest) { request in
            CommunitySearchSheet(request: request)
        }
    }

    static let localKinds: Set<Evidence.Kind> = [
        .location, .pathPattern, .fileExtension, .typeIdentifier, .modificationAge, .accessAge, .activity,
        .size, .packageStructure, .extendedAttribute, .siblingMarker, .reproducibility, .symbolicLink,
        .hardLink, .protection, .heuristic,
    ]
    static let ownershipKinds: Set<Evidence.Kind> = [.bundleIdentifier, .owner, .installedApplication, .runningApplication]

    // MARK: Parts

    @ViewBuilder
    private var headline: some View {
        Text(knowledge?.headline ?? String(localized: "Based on OriginLens's own rules."))
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("knowledgeHeadline")
        HStack(spacing: 8) {
            EvidenceTierBadge(tier: classification.evidenceTier)
            if classification.isCommunityInformed {
                // Any result that used community reports says so, even when documentation backs it too.
                CommunityBadge(isOnlySource: classification.isCommunityOnly)
            }
            if let knowledge, knowledge.independentSourceCount > 0 {
                Label(
                    Plural.sources(knowledge.independentSourceCount),
                    systemImage: "link"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("knowledgeSourceCount")
            }
        }
        if let verified = classification.lastVerifiedAt {
            Text(String(localized: "Last verified \(verified.formatted(date: .abbreviated, time: .omitted))"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("knowledgeLastVerified")
        }
    }

    /// Three observations are enough to judge the reasoning; the rest are one click away, never removed.
    @ViewBuilder
    private func evidenceGroup(title: String, symbol: String, evidence: [Evidence]) -> some View {
        if !evidence.isEmpty {
            let visible = showAllEvidence ? evidence : Array(evidence.prefix(3))
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(visible) { item in
                    Label {
                        Text(item.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: item.symbolName).foregroundStyle(.secondary)
                    }
                }
                if evidence.count > visible.count {
                    Button(String(localized: "Show all \(evidence.count)")) { showAllEvidence = true }
                        .buttonStyle(.link)
                        .font(.caption)
                        .accessibilityIdentifier("showAllEvidence")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func knowledgeEntry(_ match: KnowledgeAssessment.Match, assessment: KnowledgeAssessment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(String(localized: "What this usually is"), systemImage: "books.vertical")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Text(match.entry.title).font(.callout.weight(.semibold))
                Text(match.entry.contentKind.title)
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            Text(match.entry.pattern)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(match.entry.contentKind.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !match.entry.safetyConditions.isEmpty {
                bulletList(title: String(localized: "Safer when"), symbol: "checkmark.circle", items: match.entry.safetyConditions, tint: .green)
            }
            if !match.entry.contraindications.isEmpty {
                bulletList(title: String(localized: "Riskier when"), symbol: "exclamationmark.triangle", items: match.entry.contraindications, tint: .orange)
            }
            ForEach(match.unmetRequirements, id: \.self) { requirement in
                Label(requirement.failureSummary, systemImage: "xmark.octagon")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(assessment.notes, id: \.self) { note in
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("knowledgeEntry")
    }

    private func bulletList(title: String, symbol: String, items: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(tint)
            ForEach(items, id: \.self) { item in
                Text("• \(item)").font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func conflicts(_ assessment: KnowledgeAssessment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(String(localized: "Sources disagree"), systemImage: "arrow.triangle.branch")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            ForEach(assessment.conflicts) { conflict in
                VStack(alignment: .leading, spacing: 3) {
                    Text(conflict.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
                    ForEach(conflict.claims, id: \.self) { claim in
                        Text("• \(claim)").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("knowledgeConflicts")
    }

    @ViewBuilder
    private var sources: some View {
        if !classification.sourceReferences.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label(String(localized: "Sources"), systemImage: "link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(classification.sourceReferences) { source in
                    SourceRow(source: source)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("knowledgeSources")
        }
    }

    @ViewBuilder
    private var uncertainty: some View {
        let text = knowledge?.uncertaintyExplanation ?? String(localized: "No documented description for this location — review it yourself.")
        if !text.isEmpty {
            Label {
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "questionmark.circle")
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("knowledgeUncertainty")
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                searchRequest = model.knowledge.searchBuilder.request(for: node.path)
            } label: {
                Label(String(localized: "Search community sources…"), systemImage: "magnifyingglass")
            }
            .accessibilityIdentifier("searchCommunitySources")
            .help(String(localized: "You see exactly what would be sent first."))

            HStack(spacing: 8) {
                Text(String(localized: "Was this explanation right?")).font(.caption).foregroundStyle(.secondary)
                ForEach(FeedbackVerdict.allCases, id: \.self) { verdict in
                    Button {
                        Task {
                            await model.knowledge.record(verdict, for: classification, path: node.path)
                            model.applyKnowledgeProvider()
                            feedbackSaved = true
                            model.banners.show(
                                String(localized: "Saved on this Mac only."), symbolName: "internaldrive"
                            )
                        }
                    } label: {
                        Label(verdict.title, systemImage: verdict.symbolName).labelStyle(.iconOnly)
                    }
                    .help(verdict.title)
                    .accessibilityIdentifier("feedback.\(verdict.rawValue)")
                }
                if feedbackSaved || model.knowledge.verdict(forPath: node.path) != nil {
                    Text(String(localized: "Stored on this Mac"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .controlSize(.small)
    }
}

/// Badge showing how strong the evidence is. Never color alone: it always carries a symbol and words.
struct EvidenceTierBadge: View {
    let tier: EvidenceTier

    var body: some View {
        Label(tier.shortTitle, systemImage: tier.symbolName)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
            .help(tier.summary)
            .accessibilityLabel(tier.title)
            .accessibilityIdentifier("evidenceTierBadge")
    }

    private var tint: Color {
        switch tier {
        case .officialDocumentation, .vendorDocumentation, .openSourceDocumentation: .blue
        case .communityConsensus, .singleCommunityReport: .orange
        case .modelInference: .secondary
        }
    }
}

struct CommunityBadge: View {
    var isOnlySource = false

    var body: some View {
        Label(
            isOnlySource
                ? String(localized: "Community reports only")
                : String(localized: "Community-informed"),
            systemImage: "person.2"
        )
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.orange.opacity(0.18), in: Capsule())
            .foregroundStyle(.orange)
            .help(String(localized: "Community reports never make something safe on their own."))
            .accessibilityIdentifier("communityBadge")
    }
}

/// One source: what it is, who published it, its licence, and a link that only ever opens https.
struct SourceRow: View {
    @Environment(AppModel.self) private var model
    let source: SourceReference

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: source.tier.symbolName).foregroundStyle(.secondary)
                Button {
                    model.openExternal(source.url)
                } label: {
                    Text(source.title).font(.callout).multilineTextAlignment(.leading)
                }
                .buttonStyle(.link)
                .disabled(!source.isSafeToOpen)
                .accessibilityIdentifier("sourceLink")
            }
            HStack(spacing: 6) {
                Text(source.publisher).font(.caption).foregroundStyle(.secondary)
                Text("·").font(.caption).foregroundStyle(.tertiary)
                Text(source.tier.shortTitle).font(.caption).foregroundStyle(.secondary)
                if source.usage == .linkOnly {
                    Text("·").font(.caption).foregroundStyle(.tertiary)
                    Text(source.usage.title).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if let licence = source.licenseText {
                Text(licence).font(.caption2).foregroundStyle(.tertiary)
            }
            if let attribution = source.attributionText {
                Text(attribution).font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
