import AppKit
import OriginLensCore
import SwiftUI

/// Aggregated scan problems and environment status, without overwhelming detail.
struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                permissionsCard
                if let warning = model.environment.storageWarning ?? model.scan.persistenceWarning {
                    Label(String(localized: "Results could not be saved: \(warning)"), systemImage: "externaldrive.badge.exclamationmark")
                        .card()
                }
                if model.scan.interruptedSessionsRecovered > 0 {
                    Label(String(localized: "A previous scan was interrupted before it finished. Its partial results were kept."), systemImage: "exclamationmark.arrow.circlepath")
                        .card()
                }
                knowledgeCard
                issuesSection
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .onAppear { model.permissions.refresh() }
    }

    private var knowledgeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "Knowledge base"), systemImage: "books.vertical").font(.headline)
            LabeledContent(String(localized: "Active pack")) {
                Text(String(localized: "\(model.knowledge.descriptor.title), version \(model.knowledge.descriptor.version)"))
            }
            LabeledContent(String(localized: "Where it came from"), value: model.knowledge.descriptor.origin.title)
            LabeledContent(String(localized: "Entries"), value: model.knowledge.descriptor.entryCount.formatted())
            if !model.knowledge.isEnabled {
                Label(String(localized: "Turned off in Settings › Knowledge. OriginLens is explaining items with its built-in rules only."), systemImage: "pause.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.knowledge.loadFailures, id: \.self) { failure in
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.knowledge.validationWarnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(String(localized: "The knowledge base is a local file. OriginLens never contacts Reddit, Stack Overflow, a search engine or any other service while scanning."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diagnosticsKnowledge")
    }

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "Access"), systemImage: "hand.raised").font(.headline)
            LabeledContent(String(localized: "Full Disk Access (optional)")) {
                Text(fullDiskAccessText).foregroundStyle(model.permissions.state.fullDiskAccess == .granted ? .green : .secondary)
            }
            Text(String(localized: "Without Full Disk Access, macOS hides some locations (such as Mail, Messages and Safari data) from every app. Granting it lets OriginLens measure those folders; it never changes them without your review."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(String(localized: "Open Privacy & Security Settings")) {
                    model.permissions.openFullDiskAccessSettings()
                }
                if model.settings.settings.includeAppContainers == false {
                    Button(String(localized: "Include Other Apps' Data in Scans")) {
                        model.settings.settings.includeAppContainers = true
                    }
                    .help(String(localized: "macOS may ask for permission the next time you scan."))
                }
            }
            if model.permissions.isSandboxed {
                LabeledContent(String(localized: "Folders you granted"), value: model.permissions.state.bookmarkedFolders.count.formatted())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var fullDiskAccessText: String {
        switch model.permissions.state.fullDiskAccess {
        case .granted: String(localized: "Granted")
        case .denied: String(localized: "Not granted")
        case .notDetermined, .notApplicable: String(localized: "Unknown")
        }
    }

    @ViewBuilder
    private var issuesSection: some View {
        let counts = model.scan.session?.summary.issueCounts ?? [:]
        let issues = model.scan.issues
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(String(localized: "Scan Notes"), systemImage: "list.bullet.rectangle").font(.headline)
                Spacer()
                Button(String(localized: "Copy Summary")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summaryText(counts: counts), forType: .string)
                    model.banners.show(String(localized: "Diagnostics summary copied."), symbolName: "doc.on.clipboard")
                }
                .disabled(counts.isEmpty)
            }
            if counts.isEmpty {
                Text(model.scan.session == nil ? String(localized: "No scan yet.") : String(localized: "No problems were recorded during the last scan."))
                    .foregroundStyle(.secondary)
            }
            ForEach(ScanIssue.Kind.allCases.filter { (counts[$0.rawValue] ?? 0) > 0 }, id: \.self) { kind in
                IssueGroupRow(
                    kind: kind, count: counts[kind.rawValue] ?? 0, samples: issues.filter { $0.kind == kind }, note: note(for: kind),
                    home: model.environment.homeDirectory
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diagnosticsIssues")
    }

    /// With Full Disk Access on, what macOS still refuses is closed to every app, so the general advice to grant
    /// it no longer applies.
    private func note(for kind: ScanIssue.Kind) -> String? {
        guard kind == .privacyProtected, model.permissions.state.fullDiskAccess == .granted else { return nil }
        return String(localized: "Full Disk Access is on: these folders are kept by macOS for its own services and stay closed to other apps.")
    }

    private func summaryText(counts: [String: Int]) -> String {
        // Counts only: paths are not included so the summary can be shared safely.
        var lines = ["OriginLens \(model.environment.configuration.versionDescription)", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        for kind in ScanIssue.Kind.allCases {
            if let count = counts[kind.rawValue], count > 0 {
                lines.append("\(kind.title): \(count)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

struct IssueGroupRow: View {
    let kind: ScanIssue.Kind
    let count: Int
    let samples: [ScanIssue]
    var note: String?
    /// Paths inside it are shown with "~".
    var home: URL
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 4) {
                Text(kind.explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(samples.prefix(50)) { issue in
                    Text(DisplayPath.abbreviated(issue.path, home: home) + (issue.detail.map { " — \($0)" } ?? ""))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if count > samples.prefix(50).count {
                    Text(String(localized: "…and \(count - samples.prefix(50).count) more")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)
        } label: {
            HStack {
                Image(systemName: kind.isInformational ? "info.circle" : "exclamationmark.triangle")
                    .foregroundStyle(kind.isInformational ? Color.secondary : Color.orange)
                Text(kind.title)
                Spacer()
                Text(count.formatted()).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("issueGroup.\(kind.rawValue)")
    }
}
