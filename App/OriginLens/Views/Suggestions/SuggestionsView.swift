import AppKit
import OriginLensCore
import SwiftUI

struct SuggestionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let suggestions = model.suggestions
        Group {
            if model.scan.session == nil {
                EmptyStateView(
                    title: String(localized: "No Suggestions Yet"),
                    message: String(localized: "Scan a folder first. Suggestions appear once the scan finishes."),
                    symbolName: "sparkles",
                    actionTitle: String(localized: "Scan Home Folder"),
                    action: { model.startScan(kind: .home) }
                )
            } else if suggestions.isComputing || model.scan.isScanning {
                ProgressView(model.scan.isScanning ? String(localized: "Suggestions appear when the scan finishes…") : String(localized: "Analyzing results…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if suggestions.allCandidates.isEmpty {
                EmptyStateView(
                    title: String(localized: "No Suggestions"),
                    message: String(localized: "OriginLens found nothing it would suggest removing in this scan. That is a good sign."),
                    symbolName: "checkmark.seal"
                )
                .accessibilityIdentifier("noSuggestions")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                        SuggestionsSummary()
                            .padding(.bottom, 6)
                        ForEach(SuggestionGroup.allCases.filter { suggestions.visibleGroups.contains($0) }) { group in
                            let items = suggestions.candidates(in: group)
                            if !items.isEmpty {
                                Section {
                                    ForEach(items) { candidate in
                                        CandidateRow(candidate: candidate)
                                    }
                                } header: {
                                    GroupHeader(group: group, count: items.count, bytes: suggestions.bytes(in: group))
                                        .padding(.top, 10)
                                        .background(Theme.canvasBackground)
                                }
                            }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 1_100, alignment: .leading)
                }
                .accessibilityIdentifier("suggestionsList")
            }
        }
    }
}

struct SuggestionsSortMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var suggestions = model.suggestions
        Menu {
            Picker(String(localized: "Sort by"), selection: $suggestions.sortOrder) {
                ForEach(SuggestionSortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
            .pickerStyle(.inline)
            Divider()
            ForEach(SuggestionGroup.allCases) { group in
                Toggle(group.title, isOn: Binding(
                    get: { suggestions.visibleGroups.contains(group) },
                    set: { if $0 { suggestions.visibleGroups.insert(group) } else { suggestions.visibleGroups.remove(group) } }
                ))
            }
        } label: {
            Label(String(localized: "Sort and Filter"), systemImage: "arrow.up.arrow.down.circle")
        }
        .help(String(localized: "Sort and filter suggestions"))
        .accessibilityIdentifier("suggestionsSortMenu")
    }
}

struct SuggestionsSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            StatTile(title: String(localized: "Suggested cleanup"), value: model.suggestions.suggestedReclaimableBytes.bytesText, detail: String(localized: "estimate, overlaps removed"))
            StatTile(title: String(localized: "Regenerable data"), value: model.suggestions.safeReclaimableBytes.bytesText)
            StatTile(title: String(localized: "In review"), value: model.cleanup.count.formatted(), detail: String(localized: "items selected"))
            Button {
                model.section = .review
            } label: {
                Label(String(localized: "Open Review"), systemImage: "checklist")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.cleanup.count == 0)
            .accessibilityIdentifier("openReviewButton")
        }
        .card()
    }
}

struct GroupHeader: View {
    @Environment(AppModel.self) private var model
    let group: SuggestionGroup
    let count: Int
    let bytes: Int64

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: group.symbolName)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.title).font(.headline)
                Text(group.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(Plural.items(count)) · \(bytes.bytesText)")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if group == .safeCleanup {
                Button(String(localized: "Add All to Review")) {
                    for candidate in model.suggestions.candidates(in: group) where !model.cleanup.contains(path: candidate.url.path) {
                        model.addToReview(candidate)
                    }
                }
                .controlSize(.small)
                .accessibilityIdentifier("addAllSafeButton")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }
}

struct CandidateRow: View {
    @Environment(AppModel.self) private var model
    let candidate: CleanupCandidate
    @State private var expanded = InterfaceDefaults.disclosuresStartOpen
    @State private var isHovering = false

    var body: some View {
        let inReview = model.cleanup.contains(path: candidate.url.path)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(
                    get: { inReview },
                    set: { _ in model.toggleReview(candidate, duplicateCopyCount: duplicateCopyCount) }
                )) {
                    EmptyView()
                }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(candidate.safetyLevel == .protected)
                .accessibilityLabel(inReview ? String(localized: "Remove \(candidate.name) from review") : String(localized: "Add \(candidate.name) to review"))
                .accessibilityIdentifier("reviewToggle.\(candidate.name)")

                CategoryIcon(category: candidate.category, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.name).font(.body.weight(.medium)).lineLimit(1)
                    Text([candidate.classification.origin, candidate.classification.categoryPath.last].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if candidate.appearsActivelyUsed {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundStyle(.orange)
                        .help(String(localized: "Changed recently — may be in use"))
                        .accessibilityLabel(String(localized: "Recently active"))
                }
                SafetyBadge(level: candidate.safetyLevel)
                Text(candidate.reclaimableBytes.bytesText)
                    .font(.body.monospacedDigit())
                    .frame(width: 84, alignment: .trailing)
                // The row opens: say so, instead of leaving people to discover it by clicking.
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isHovering ? .secondary : .tertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            // The explanation lives in the inspector. A row repeats only what changes the decision.
            if candidate.appearsActivelyUsed {
                Label(String(localized: "Changed recently — quit the app that uses it first."), systemImage: "waveform.path.ecg")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.leading, 62)
            }
            if candidate.classification.isCommunityOnly {
                Label(String(localized: "Based on community reports — review before removing."), systemImage: "person.2")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.leading, 62)
            }
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text(candidate.classification.explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(DisplayPath.abbreviated(candidate.url.path, home: model.environment.homeDirectory)).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    if let modified = candidate.modifiedAt {
                        Text(String(localized: "Last modified \(modified.formatted(date: .abbreviated, time: .omitted))")).font(.caption)
                    }
                    Text(candidate.classification.riskDescription).font(.caption)
                    ForEach(candidate.classification.evidence.prefix(6)) { evidence in
                        Label(evidence.summary, systemImage: evidence.symbolName).font(.caption)
                    }
                    HStack {
                        Button(String(localized: "Show in Finder")) { model.revealInFinder(candidate.url) }
                        if let id = candidate.nodeID {
                            Button(String(localized: "Show in Explorer")) { model.show(id) }
                        }
                    }
                    .controlSize(.small)
                }
                .padding(.leading, 62)
            }
        }
        .card(padding: 12)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(isHovering ? 0.45 : 0), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .onTapGesture {
            expanded.toggle()
            if let id = candidate.nodeID {
                model.select(id)
            }
        }
        .help(String(localized: "Click to inspect this item"))
        .accessibilityElement(children: .contain)
        .accessibilityHint(String(localized: "Opens the details for this item"))
        .accessibilityIdentifier("candidateRow.\(candidate.name)")
    }

    private var duplicateCopyCount: Int? {
        guard let groupID = candidate.duplicateGroupID else { return nil }
        return model.duplicates.groups.first { $0.id == groupID }?.physicalCopyCount
    }
}
