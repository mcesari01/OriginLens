import OriginLensCore
import SwiftUI

/// What the selected item is, why it exists, whether it is safe, and the evidence behind that assessment.
struct NodeInspectorView: View {
    @Environment(AppModel.self) private var model
    @State private var showWhy = InterfaceDefaults.disclosuresStartOpen
    @State private var showDetails = InterfaceDefaults.disclosuresStartOpen

    var body: some View {
        let inspector = model.inspector
        if let node = inspector.node {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let classification = inspector.classification {
                        decisionCard(classification, node: node)
                        whyDisclosure(classification, node: node)
                        detailsDisclosure(classification, node: node)
                    } else {
                        identity(node)
                        ProgressView(String(localized: "Analyzing…"))
                            .frame(maxWidth: .infinity)
                    }
                    secondaryActions(node)
                }
                .padding(16)
            }
            .accessibilityIdentifier("inspector")
        } else {
            InspectorPlaceholder()
        }
    }

    /// Name, category and icon. The path is not here on purpose: it is long, it is rarely what the
    /// reader needs, and it pushed the decision below the fold.
    private func identity(_ node: FileNode) -> some View {
        HStack(spacing: 10) {
            CategoryIcon(category: model.inspector.classification?.category ?? node.compactClassification.category, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("inspectorName")
                Text((model.inspector.classification?.categoryPath ?? [node.compactClassification.category.title]).joined(separator: " › "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The decision, first: what it is, how big it is, what happens if you act, and the action itself.
    private func decisionCard(_ classification: ClassificationResult, node: FileNode) -> some View {
        let level = classification.safetyLevel
        return VStack(alignment: .leading, spacing: 10) {
            identity(node)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                SafetyBadge(level: level)
                Text((node.allocatedByteSize ?? node.byteSize).bytesText)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("inspectorRecommendation")

            if level == .protected {
                Text(protectionReason(classification))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("inspectorExplanation")
                Text(String(localized: "OriginLens will not offer it for removal."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("protectedBanner")
            } else {
                Text(Self.firstSentence(of: classification.explanation))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("inspectorExplanation")
                Text(ConsequenceSummary.text(for: classification))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("inspectorConsequence")
                decisionWarnings(classification)
                primaryAction(node, level: level)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
    }

    /// Only the warnings that change what the reader should do stay in the decision card.
    @ViewBuilder
    private func decisionWarnings(_ classification: ClassificationResult) -> some View {
        if classification.appearsActivelyUsed {
            Label(String(localized: "Changed recently — it may be in use."), systemImage: "waveform.path.ecg")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if classification.isCommunityOnly {
            Label(String(localized: "Based on community reports — review before removing."), systemImage: "person.2")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("communityOnlyNotice")
        }
    }

    @ViewBuilder
    private func primaryAction(_ node: FileNode, level: SafetyLevel) -> some View {
        if node.canBeReviewedForCleanup && level != .protected {
            if model.cleanup.contains(path: node.path) {
                Button {
                    model.cleanup.remove(path: node.path)
                } label: {
                    Label(String(localized: "Remove from Review"), systemImage: "minus.circle")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .accessibilityIdentifier("inspectorRemoveFromReview")
            } else {
                Button {
                    model.addToReview(nodeID: node.id)
                } label: {
                    Label(String(localized: "Add to Review"), systemImage: "plus.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("inspectorAddToReview")
            }
        }
    }

    /// Everything that answers “why do you think that?”, closed until it is asked for.
    private func whyDisclosure(_ classification: ClassificationResult, node: FileNode) -> some View {
        DisclosureCard(
            title: classification.safetyLevel == .protected
                ? String(localized: "Why is it protected?")
                : String(localized: "Why?"),
            symbolName: "questionmark.circle",
            isExpanded: $showWhy,
            identifier: "inspectorWhy"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if Self.firstSentence(of: classification.explanation) != classification.explanation {
                    Text(classification.explanation)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let origin = classification.origin {
                    LabeledContent(String(localized: "Probable origin"), value: origin)
                }
                if let claim = model.inspector.claimRoot {
                    Button {
                        model.show(claim.id)
                    } label: {
                        Label(String(localized: "Part of “\(claim.name)”"), systemImage: "arrow.up.forward.square")
                    }
                    .buttonStyle(.link)
                }
                KnowledgeSection(classification: classification, node: node)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The numbers, the path and the identifiers: true, useful when checking, and never the first thing
    /// a person has to read.
    private func detailsDisclosure(_ classification: ClassificationResult, node: FileNode) -> some View {
        DisclosureCard(
            title: String(localized: "Show details"),
            symbolName: "info.circle",
            isExpanded: $showDetails,
            identifier: "inspectorDetails"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text(DisplayPath.abbreviated(node.path, home: model.environment.homeDirectory))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("inspectorPath")
                if node.allocatedByteSize != node.byteSize {
                    LabeledContent(String(localized: "On disk"), value: (node.allocatedByteSize ?? node.byteSize).bytesText)
                    LabeledContent(String(localized: "Logical size"), value: node.byteSize.bytesText)
                }
                // A protected item is never offered, so a confidence or a risk percentage for it would
                // describe a decision that is not being made.
                if classification.safetyLevel != .protected {
                    ScoreRow(
                        title: String(localized: "Confidence"), value: classification.confidence,
                        tint: .accentColor, description: classification.confidenceDescription
                    )
                    ScoreRow(
                        title: String(localized: "Risk"), value: classification.riskScore,
                        tint: Theme.safetyColor(classification.safetyLevel), description: classification.riskDescription
                    )
                }
                detailsSection(node)
                if let metadata = model.inspector.metadata {
                    metadataSection(metadata)
                }
                relatedSection
                Text(String(localized: "Rule: \(classification.ruleIdentifier)"))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func secondaryActions(_ node: FileNode) -> some View {
        HStack {
            Button {
                model.revealInFinder(node.url)
            } label: {
                Label(String(localized: "Show in Finder"), systemImage: "finder")
            }
            .help(String(localized: "Show in Finder"))
            if node.kind.isContainer && !node.isSmallItemsGroup {
                Button {
                    model.rescan(node.id)
                } label: {
                    Label(String(localized: "Rescan"), systemImage: "arrow.clockwise")
                }
                .help(String(localized: "Rescan"))
                .disabled(model.scan.isScanning)
                if node.depth > 0 {
                    Button {
                        model.excludeFromFutureScans(path: node.path)
                    } label: {
                        Label(String(localized: "Exclude"), systemImage: "eye.slash")
                    }
                    .help(String(localized: "Exclude from future scans"))
                }
            }
        }
        .controlSize(.small)
        .labelStyle(.iconOnly)
    }

    private func protectionReason(_ classification: ClassificationResult) -> String {
        classification.evidence.first { $0.kind == .protection }?.summary ?? classification.safetyLevel.summary
    }

    /// The first sentence of an explanation; the rest stays under “Why?”.
    static func firstSentence(of text: String) -> String {
        guard let range = text.range(of: ". ") else { return text }
        return String(text[..<range.lowerBound]) + "."
    }

    private func detailsSection(_ node: FileNode) -> some View {
        InspectorSection(title: String(localized: "Details"), symbolName: "info.circle") {
            LabeledContent(String(localized: "Kind"), value: kindTitle(node))
            if node.kind.isContainer || node.isSmallItemsGroup {
                LabeledContent(String(localized: "Items"), value: node.fileCount.formatted())
            }
            if let modified = node.modifiedAt {
                LabeledContent(String(localized: "Modified"), value: modified.formatted(date: .abbreviated, time: .shortened))
            }
            if node.kind.isContainer, let newest = node.newestModifiedAt {
                LabeledContent(String(localized: "Newest item inside"), value: newest.formatted(date: .abbreviated, time: .shortened))
            }
            if let accessed = node.accessedAt, !node.kind.isContainer {
                LabeledContent(String(localized: "Last opened"), value: accessed.formatted(date: .abbreviated, time: .omitted))
            }
            if let created = node.createdAt {
                LabeledContent(String(localized: "Created"), value: created.formatted(date: .abbreviated, time: .omitted))
            }
            LabeledContent(String(localized: "Scan status"), value: node.scanState.title)
            if node.flags.contains(.hardLinked) {
                Label(String(localized: "Hard-linked: removing one link frees no space while another link exists."), systemImage: "link.badge.plus")
                    .font(.caption)
            }
            if node.flags.contains(.dataless) {
                Label(String(localized: "Stored in the cloud, not on this Mac."), systemImage: "icloud")
                    .font(.caption)
            }
        }
    }

    private func metadataSection(_ metadata: DeepMetadata) -> some View {
        InspectorSection(title: String(localized: "Metadata"), symbolName: "tag") {
            if let type = metadata.typeDescription ?? metadata.typeIdentifier {
                LabeledContent(String(localized: "Type"), value: type)
            }
            if let owner = metadata.ownerName {
                LabeledContent(String(localized: "Owner"), value: "\(owner):\(metadata.groupName ?? "")")
            }
            if let permissions = metadata.permissions {
                LabeledContent(String(localized: "Permissions"), value: permissions).monospaced()
            }
            if let bundle = metadata.bundleIdentifier {
                LabeledContent(String(localized: "Bundle identifier"), value: bundle)
            }
            if let version = metadata.bundleVersion {
                LabeledContent(String(localized: "Version"), value: version)
            }
            if let signature = metadata.codeSignature {
                LabeledContent(String(localized: "Signed by"), value: signature)
            }
            if let agent = metadata.quarantineAgent {
                LabeledContent(String(localized: "Downloaded with"), value: agent)
            }
            if let source = metadata.downloadSources.first {
                LabeledContent(String(localized: "Downloaded from"), value: URL(string: source)?.host ?? source)
            }
            if let destination = metadata.symbolicLinkDestination {
                LabeledContent(String(localized: "Points to"), value: destination)
            }
            if !metadata.extendedAttributeNames.isEmpty {
                LabeledContent(String(localized: "Extended attributes"), value: metadata.extendedAttributeNames.count.formatted())
                    .help(metadata.extendedAttributeNames.joined(separator: "\n"))
            }
        }
    }

    @ViewBuilder
    private var relatedSection: some View {
        if !model.inspector.related.isEmpty {
            InspectorSection(title: String(localized: "Related items"), symbolName: "square.stack.3d.up") {
                ForEach(model.inspector.related) { related in
                    Button {
                        model.show(related.id)
                    } label: {
                        HStack {
                            Text(related.name).lineLimit(1)
                            Spacer()
                            Text((related.allocatedByteSize ?? related.byteSize).bytesText).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func kindTitle(_ node: FileNode) -> String {
        switch node.kind {
        case .directory: String(localized: "Folder")
        case .file: String(localized: "File")
        case .package: String(localized: "Package")
        case .symbolicLink: String(localized: "Symbolic link")
        case .smallItems: String(localized: "Group of smaller files")
        }
    }
}

struct InspectorSection<Content: View>: View {
    let title: String
    let symbolName: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbolName)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }
}

struct ScoreRow: View {
    let title: String
    let value: Double
    let tint: Color
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.callout)
                Spacer()
                Text(value.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().font(.callout.weight(.semibold))
            }
            ProgressView(value: value).tint(tint)
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
    }
}
