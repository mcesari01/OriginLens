import OriginLensCore
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedOperation: UUID?

    var body: some View {
        let operations = model.cleanup.operations
        Group {
            if operations.isEmpty {
                EmptyStateView(
                    title: String(localized: "No Cleanup History"),
                    message: String(localized: "Every cleanup and dry run is recorded here, with what was moved, skipped or failed."),
                    symbolName: "clock.arrow.circlepath"
                )
            } else {
                // A split view inside the detail column renegotiates its constraints on every display
                // pass on macOS 26+, until AppKit gives up and aborts the app. A fixed-width list and a
                // divider produce the same layout without the negotiation.
                HStack(spacing: 0) {
                    List(operations, selection: $selectedOperation) { operation in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Image(systemName: icon(for: operation.state))
                                    .foregroundStyle(tint(for: operation.state))
                                Text(operation.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.body.weight(.medium))
                            }
                            Text(summary(for: operation))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .tag(operation.id)
                    }
                    .frame(width: 260)
                    .accessibilityIdentifier("historyOperations")

                    Divider()

                    Group {
                        if let id = selectedOperation ?? operations.first?.id, let operation = operations.first(where: { $0.id == id }) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(summary(for: operation)).font(.headline)
                                    ForEach(model.cleanup.entriesByOperation[operation.id] ?? []) { entry in
                                        EntryRow(entry: entry, symbol: symbol(for: entry.status), tint: entryTint(entry.status))
                                        Divider()
                                    }
                                }
                                .padding(20)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("historyDetail")
                            }
                        } else {
                            Text(String(localized: "Select an operation.")).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task { await model.cleanup.loadHistory() }
    }

    private func summary(for operation: CleanupOperation) -> String {
        if operation.isDryRun {
            return String(localized: "Dry run · \(operation.itemCount) items · \(operation.plannedBytes.bytesText)")
        }
        return String(localized: "\(operation.itemCount) items · \(operation.movedBytes.bytesText) moved to Trash")
    }

    private func icon(for state: CleanupOperationState) -> String {
        switch state {
        case .completed: "checkmark.circle.fill"
        case .completedWithIssues: "exclamationmark.circle.fill"
        case .dryRun: "eye.circle.fill"
        case .cancelled, .interrupted: "xmark.circle.fill"
        case .running: "clock.fill"
        }
    }

    private func tint(for state: CleanupOperationState) -> Color {
        switch state {
        case .completed: .green
        case .completedWithIssues, .interrupted: .orange
        case .dryRun, .running: .secondary
        case .cancelled: .red
        }
    }

    private func symbol(for status: CleanupEntryStatus) -> String {
        switch status {
        case .movedToTrash: "trash"
        case .restored: "arrow.uturn.backward.circle"
        case .failed: "xmark.octagon"
        case .skipped: "hand.raised"
        case .simulated: "eye"
        case .pending, .needsVerification: "questionmark.circle"
        }
    }

    private func entryTint(_ status: CleanupEntryStatus) -> Color {
        switch status {
        case .movedToTrash, .restored: .green
        case .failed: .red
        case .skipped, .needsVerification, .pending: .orange
        case .simulated: .secondary
        }
    }
}
