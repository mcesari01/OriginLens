import OriginLensCleanup
import OriginLensCore
import SwiftUI

/// Review before anything moves: exact items, total, risk summary, skipped items and an
/// explicit confirmation. Execution moves items to the Trash; nothing is deleted permanently.
struct CleanupReviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cleanup = model.cleanup
        Group {
            if let report = cleanup.lastReport {
                CleanupResultView(report: report)
            } else if cleanup.requests.isEmpty {
                EmptyStateView(
                    title: String(localized: "Nothing to Review"),
                    message: String(localized: "Add items from Suggestions or the Explorer. You will see exactly what would happen before anything is moved."),
                    symbolName: "checklist",
                    actionTitle: model.suggestions.allCandidates.isEmpty ? nil : String(localized: "Open Suggestions"),
                    action: { model.section = .suggestions }
                )
                .accessibilityIdentifier("reviewEmptyState")
            } else if let plan = cleanup.plan {
                ReviewContent(plan: plan)
            } else {
                ProgressView()
            }
        }
        .onAppear { model.cleanup.refreshPlan() }
    }
}

struct ReviewContent: View {
    @Environment(AppModel.self) private var model
    let plan: CleanupPlan

    var body: some View {
        @Bindable var cleanup = model.cleanup
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summary
                    if let recovery = cleanup.recovery {
                        RecoveryNotice(report: recovery)
                    }
                    if !plan.items.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(String(localized: "Will be moved to the Trash")).font(.headline)
                            ForEach(plan.items) { item in
                                PlannedItemRow(item: item)
                            }
                        }
                    }
                    if !plan.skipped.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(String(localized: "Will be skipped")).font(.headline)
                            ForEach(plan.skipped) { skipped in
                                SkippedItemRow(item: skipped)
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("skippedItems")
                    }
                    if let dryRun = cleanup.dryRunReport {
                        DryRunSummary(report: dryRun)
                    }
                }
                .padding(24)
                .frame(maxWidth: 980, alignment: .leading)
            }
            Divider()
            confirmationBar
        }
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: 18) {
            StatTile(title: String(localized: "Items"), value: plan.items.count.formatted(), detail: String(localized: "\(plan.skipped.count) skipped"))
            StatTile(title: String(localized: "Reclaimable"), value: plan.totalBytes.bytesText, detail: String(localized: "after you empty the Trash"))
                .accessibilityIdentifier("reviewTotal")
            VStack(alignment: .leading, spacing: 6) {
                Text(String(localized: "Risk summary")).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(SafetyLevel.allCases.filter { (plan.countsBySafety[$0] ?? 0) > 0 }, id: \.self) { level in
                        HStack(spacing: 3) {
                            SafetyBadge(level: level, compact: true)
                            Text("\(plan.countsBySafety[level] ?? 0)").font(.caption.monospacedDigit())
                        }
                    }
                }
                if plan.activeItemCount > 0 {
                    Label(String(localized: "\(plan.activeItemCount) recently active — quit related apps first"), systemImage: "waveform.path.ecg")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "Clear Review"), role: .destructive) {
                model.cleanup.clear()
            }
        }
        .card()
    }

    private var confirmationBar: some View {
        @Bindable var cleanup = model.cleanup
        return HStack(spacing: 14) {
            Toggle(isOn: $cleanup.isConfirmed) {
                Text(String(localized: "I reviewed these \(plan.items.count) items and want to move them to the Trash."))
            }
            .toggleStyle(.checkbox)
            .disabled(plan.items.isEmpty || cleanup.isExecuting)
            .accessibilityIdentifier("reviewConfirmationCheckbox")
            Spacer()
            if let progress = cleanup.executionProgress {
                ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                    .frame(width: 120)
            }
            Button {
                Task { await model.cleanup.runDryRun() }
            } label: {
                Label(String(localized: "Dry Run"), systemImage: "eye")
            }
            .disabled(plan.items.isEmpty || cleanup.isExecuting)
            .accessibilityIdentifier("dryRunButton")
            Button {
                Task { await model.cleanup.execute() }
            } label: {
                Label(String(localized: "Move \(plan.items.count) Items to Trash"), systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!cleanup.isConfirmed || plan.items.isEmpty || cleanup.isExecuting)
            .accessibilityIdentifier("moveToTrashButton")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.bar)
    }
}

struct PlannedItemRow: View {
    @Environment(AppModel.self) private var model
    let item: PlannedCleanupItem

    var body: some View {
        let candidate = item.candidate
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                CategoryIcon(category: candidate.category, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(candidate.name).font(.body.weight(.medium))
                    Text(DisplayPath.abbreviated(candidate.url.path, home: model.environment.homeDirectory)).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                SafetyBadge(level: candidate.safetyLevel)
                Text(candidate.reclaimableBytes.bytesText).monospacedDigit().frame(width: 84, alignment: .trailing)
                Button {
                    model.cleanup.remove(path: candidate.url.path)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Remove \(candidate.name) from review"))
            }
            // The explanation was already read in the Suggestions list and the inspector. This screen is
            // about identity, size and risk: what is about to move, and what could go wrong.
            ForEach(item.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .card(padding: 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plannedItem.\(candidate.name)")
    }
}

struct SkippedItemRow: View {
    @Environment(AppModel.self) private var model
    let item: SkippedCleanupItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: item.reason.isInformational ? "arrow.turn.down.right" : "hand.raised.fill")
                    .foregroundStyle(item.reason.isInformational ? Color.secondary : Color.orange)
                Text(item.candidate.name).font(.body.weight(.medium))
                Spacer()
                Text(item.candidate.reclaimableBytes.bytesText).monospacedDigit().foregroundStyle(.secondary)
            }
            Text(item.reason.explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if item.reason == .highRiskNotConfirmed {
                Toggle(isOn: Binding(
                    get: { model.cleanup.confirmedHighRiskIDs.contains(item.request.path) },
                    set: { isOn in
                        if isOn { model.cleanup.confirmedHighRiskIDs.insert(item.request.path) } else { model.cleanup.confirmedHighRiskIDs.remove(item.request.path) }
                    }
                )) {
                    Text(String(localized: "I understand this item is high risk and still want it moved to the Trash."))
                }
                .toggleStyle(.checkbox)
                .font(.callout)
            }
        }
        .card(padding: 12)
        .accessibilityElement(children: .contain)
    }
}

struct DryRunSummary: View {
    let report: CleanupReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(String(localized: "Dry run result"), systemImage: "eye").font(.headline)
            Text(String(localized: "Nothing was moved. If you confirm now, \(report.simulated.count) items (\(report.simulated.reduce(Int64(0)) { $0 + $1.allocatedBytes }.bytesText)) would be moved to the Trash and \(report.skipped.count + report.plannedSkips.count) would be skipped."))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("dryRunResult")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct RecoveryNotice: View {
    let report: JournalRecoveryReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(String(localized: "A previous cleanup was interrupted"), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.headline)
            Text(String(localized: "\(report.notMoved.count) items were not moved. \(report.needsVerification.count) items may have been moved — check the Trash. Details are in History."))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

struct CleanupResultView: View {
    @Environment(AppModel.self) private var model
    let report: CleanupReport

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(systemName: report.failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(report.failed.isEmpty ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "\(Plural.items(report.moved.count)) moved to the Trash"))
                            .font(.title2.weight(.semibold))
                            .accessibilityIdentifier("cleanupResultTitle")
                        Text(String(localized: "\(report.movedBytes.bytesText) will be freed when you empty the Trash. Nothing was deleted permanently."))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                HStack {
                    Button {
                        model.openTrash()
                    } label: {
                        Label(String(localized: "Open Trash"), systemImage: "trash")
                    }
                    .accessibilityIdentifier("openTrashButton")
                    Button {
                        Task { await model.cleanup.restoreAll(in: report) }
                    } label: {
                        Label(String(localized: "Undo — Put Items Back"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!report.moved.contains { $0.status == .movedToTrash })
                    .accessibilityIdentifier("undoCleanupButton")
                    Button(String(localized: "View History")) { model.section = .history }
                    Spacer()
                    Button(String(localized: "Done")) { model.cleanup.dismissReport() }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("cleanupDoneButton")
                }
                if !report.moved.isEmpty {
                    ResultSection(title: String(localized: "Moved"), entries: report.moved, symbol: "checkmark.circle", tint: .green)
                }
                if !report.failed.isEmpty {
                    ResultSection(title: String(localized: "Failed"), entries: report.failed, symbol: "xmark.octagon", tint: .red)
                }
                if !report.skipped.isEmpty || !report.plannedSkips.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "Skipped")).font(.headline)
                        ForEach(report.skipped) { entry in
                            EntryRow(entry: entry, symbol: "hand.raised", tint: .orange)
                        }
                        ForEach(report.plannedSkips) { skipped in
                            HStack {
                                Image(systemName: "hand.raised").foregroundStyle(.orange)
                                Text(skipped.candidate.name)
                                Text(skipped.reason.explanation).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Text(String(localized: "To recover an item later, open the Trash in Finder, select it and choose File › Put Back, or use History in OriginLens."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !report.moved.isEmpty {
                    SupportCard()
                }
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .accessibilityIdentifier("cleanupResult")
    }
}

struct ResultSection: View {
    let title: String
    let entries: [CleanupJournalEntry]
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ForEach(entries) { entry in
                EntryRow(entry: entry, symbol: symbol, tint: tint)
            }
        }
    }
}

struct EntryRow: View {
    @Environment(AppModel.self) private var model
    let entry: CleanupJournalEntry
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(entry.name).font(.body.weight(.medium))
                Text(entry.status.title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(entry.allocatedBytes.bytesText).monospacedDigit().foregroundStyle(.secondary)
                if entry.canBeRestored {
                    Button(String(localized: "Put Back")) {
                        Task { await model.cleanup.restore(entry) }
                    }
                    .controlSize(.small)
                }
            }
            Text(entry.originalPath).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if let message = model.cleanup.restoreMessages[entry.id] ?? entry.message {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }
}
