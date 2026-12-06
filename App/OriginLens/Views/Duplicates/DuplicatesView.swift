import OriginLensCore
import SwiftUI

struct DuplicatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let duplicates = model.duplicates
        Group {
            if model.scan.tree == nil {
                EmptyStateView(
                    title: String(localized: "Scan First"),
                    message: String(localized: "Duplicate analysis works on the results of a scan."),
                    symbolName: "square.on.square"
                )
            } else {
                switch duplicates.phase {
                case .idle:
                    intro
                case .running(let progress):
                    running(progress)
                case .failed(let message):
                    VStack(spacing: 12) {
                        Text(message)
                        Button(String(localized: "Try Again")) { model.startDuplicateAnalysis() }
                    }
                case .finished:
                    results
                }
            }
        }
    }

    private var intro: some View {
        VStack(spacing: 18) {
            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text(String(localized: "Find Duplicate Files")).font(.title2.weight(.semibold))
            // No fixedSize here: outside a scroll view, a height that depends on the width makes the split view
            // renegotiate its minimum size on every layout pass, and AppKit ends the app (macOS 26+).
            Text(String(localized: "OriginLens compares files of the same size, then reads them on this Mac to compute fingerprints (SHA-256). Files stored only in iCloud are skipped so nothing is downloaded. Nothing leaves this Mac, and duplicates are never removed automatically."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 520)
            Text(String(localized: "Files smaller than \(model.settings.settings.duplicateOptions.minimumFileSize.bytesText) are ignored."))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                model.startDuplicateAnalysis()
            } label: {
                Label(String(localized: "Start Duplicate Analysis"), systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.scan.isScanning)
            .accessibilityIdentifier("startDuplicatesButton")
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func running(_ progress: DuplicateScanProgress) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: progress.candidatesTotal > 0 ? Double(progress.candidatesProcessed) / Double(progress.candidatesTotal) : nil)
                .frame(width: 320)
            Text(stageTitle(progress.stage)).font(.headline)
            Text(String(localized: "\(progress.candidatesProcessed) of \(progress.candidatesTotal) files · \(progress.bytesHashed.bytesText) read"))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Button(String(localized: "Cancel")) { model.duplicates.cancel() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var results: some View {
        let duplicates = model.duplicates
        return Group {
            if duplicates.groups.isEmpty {
                EmptyStateView(
                    title: String(localized: "No Duplicates Found"),
                    message: String(localized: "No identical files above the size threshold were found."),
                    symbolName: "checkmark.seal",
                    actionTitle: String(localized: "Analyze Again"),
                    action: { model.startDuplicateAnalysis() }
                )
            } else {
                List {
                    HStack(spacing: 16) {
                        StatTile(title: String(localized: "Groups"), value: duplicates.groups.count.formatted())
                        StatTile(title: String(localized: "Potentially reclaimable"), value: duplicates.reclaimableBytes.bytesText, detail: String(localized: "keeping one copy of each"))
                        Button(String(localized: "Show in Suggestions")) {
                            model.publishDuplicateSuggestions()
                            model.section = .suggestions
                        }
                        Button(String(localized: "Analyze Again")) { model.startDuplicateAnalysis() }
                    }
                    .listRowSeparator(.hidden)
                    ForEach(duplicates.groups) { group in
                        DuplicateGroupSection(group: group)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func stageTitle(_ stage: DuplicateScanProgress.Stage) -> String {
        switch stage {
        case .groupingBySize: String(localized: "Grouping files by size…")
        case .comparingMetadata: String(localized: "Comparing metadata…")
        case .partialHashing: String(localized: "Comparing the beginning and end of candidates…")
        case .fullHashing: String(localized: "Verifying full contents…")
        case .finished: String(localized: "Finished")
        }
    }
}

struct DuplicateGroupSection: View {
    @Environment(AppModel.self) private var model
    let group: DuplicateGroup

    var body: some View {
        let keep = model.duplicates.suggestedKeep(in: group)
        Section {
            ForEach(group.copies) { copy in
                HStack(spacing: 10) {
                    if copy.id == keep?.id {
                        Label(String(localized: "Keep"), systemImage: "star.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.yellow)
                            .frame(width: 64, alignment: .leading)
                            .help(String(localized: "Suggested copy to keep"))
                    } else {
                        let candidate = model.duplicates.candidate(for: copy, in: group)
                        Toggle(isOn: Binding(
                            get: { model.cleanup.contains(path: copy.url.path) },
                            set: { _ in model.toggleReview(candidate, duplicateCopyCount: group.physicalCopyCount) }
                        )) {
                            Text(String(localized: "Review"))
                        }
                        .toggleStyle(.checkbox)
                        .frame(width: 64, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(copy.url.lastPathComponent).lineLimit(1)
                        Text(DisplayPath.abbreviated(copy.url.deletingLastPathComponent().path, home: model.environment.homeDirectory)).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if copy.isInSensitiveLocation {
                        Image(systemName: "shippingbox").foregroundStyle(.orange).help(String(localized: "Inside an app bundle or package-managed folder"))
                    }
                    Text(copy.modifiedAt?.formatted(date: .abbreviated, time: .omitted) ?? "—").font(.caption).foregroundStyle(.secondary)
                    Button {
                        model.revealInFinder(copy.url)
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(localized: "Show in Finder"))
                }
            }
            Text(group.recommendation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } header: {
            HStack {
                Text(group.copies.first?.url.lastPathComponent ?? "").font(.headline)
                Spacer()
                Text(String(localized: "\(Plural.copies(group.copyCount)) · \(group.totalBytes.bytesText) total · \(group.reclaimableBytes.bytesText) reclaimable"))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}
