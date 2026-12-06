import Foundation
import OriginLensCore

/// Result of executing (or simulating) a cleanup plan.
public struct CleanupReport: Sendable, Hashable {
    public var operation: CleanupOperation
    public var moved: [CleanupJournalEntry]
    public var simulated: [CleanupJournalEntry]
    public var skipped: [CleanupJournalEntry]
    public var failed: [CleanupJournalEntry]
    /// Items the planner skipped before execution started.
    public var plannedSkips: [SkippedCleanupItem]
    public var journalError: String?

    public init(
        operation: CleanupOperation,
        moved: [CleanupJournalEntry],
        simulated: [CleanupJournalEntry],
        skipped: [CleanupJournalEntry],
        failed: [CleanupJournalEntry],
        plannedSkips: [SkippedCleanupItem],
        journalError: String? = nil
    ) {
        self.operation = operation
        self.moved = moved
        self.simulated = simulated
        self.skipped = skipped
        self.failed = failed
        self.plannedSkips = plannedSkips
        self.journalError = journalError
    }

    public var movedBytes: Int64 { moved.reduce(0) { $0 + $1.allocatedBytes } }
}

public struct JournalRecoveryReport: Sendable, Hashable {
    public var interruptedOperations: Int
    public var notMoved: [CleanupJournalEntry]
    public var needsVerification: [CleanupJournalEntry]

    public var isEmpty: Bool { interruptedOperations == 0 && notMoved.isEmpty && needsVerification.isEmpty }
}

/// Executes cleanup plans with a write-ahead journal.
///
/// For every item: (1) a `pending` journal entry is written, (2) all safety checks run again, (3) the item is
/// moved to the Trash, (4) the entry is updated. If the app stops between (1) and (4), the next launch finds the
/// pending entry and verifies what happened (`recoverInterruptedOperations`).
public actor CleanupCoordinator {
    public nonisolated let planner: CleanupPlanner
    public nonisolated let trash: any TrashService
    public nonisolated let journal: any CleanupJournalRepository
    private let fileSystem: any CleanupFileSystem

    public init(planner: CleanupPlanner, trash: any TrashService, journal: any CleanupJournalRepository) {
        self.planner = planner
        self.trash = trash
        self.journal = journal
        fileSystem = planner.fileSystem
    }

    public func execute(
        _ plan: CleanupPlan,
        dryRun: Bool,
        confirmedHighRiskIDs: Set<String> = [],
        progress: @escaping @Sendable (_ completed: Int, _ total: Int) -> Void = { _, _ in }
    ) async -> CleanupReport {
        var operation = CleanupOperation(isDryRun: dryRun, plannedBytes: plan.totalBytes, itemCount: plan.items.count)
        if dryRun { operation.state = .dryRun }
        var report = CleanupReport(operation: operation, moved: [], simulated: [], skipped: [], failed: [], plannedSkips: plan.skipped)
        do {
            try await journal.createOperation(operation)
        } catch {
            // Without a journal there is no recovery path, so nothing is moved.
            report.journalError = error.localizedDescription
            if !dryRun {
                operation.state = .cancelled
                report.operation = operation
                return report
            }
        }

        for (index, item) in plan.items.enumerated() {
            if Task.isCancelled {
                operation.state = .cancelled
                break
            }
            let candidate = item.candidate
            var entry = CleanupJournalEntry(
                operationID: operation.id, originalPath: item.request.path, allocatedBytes: candidate.allocatedBytes,
                category: candidate.category, safetyLevel: candidate.safetyLevel,
                ruleIdentifier: candidate.classification.ruleIdentifier, explanation: candidate.classification.explanation,
                status: dryRun ? .simulated : .pending
            )
            if dryRun {
                if let reason = planner.validate(item.request, confirmedHighRisk: confirmedHighRiskIDs.contains(item.id)) {
                    entry.status = .skipped
                    entry.message = reason.explanation
                    report.skipped.append(entry)
                } else {
                    report.simulated.append(entry)
                }
                try? await journal.upsertEntry(entry)
                progress(index + 1, plan.items.count)
                continue
            }

            do {
                try await journal.upsertEntry(entry)
            } catch {
                entry.status = .skipped
                entry.message = L10n.string("cleanup.journalFailed", "Skipped because the cleanup journal could not be written.")
                report.skipped.append(entry)
                progress(index + 1, plan.items.count)
                continue
            }

            // Re-validate immediately before moving (the file system may have changed since the review).
            if let reason = planner.validate(item.request, confirmedHighRisk: confirmedHighRiskIDs.contains(item.id)) {
                entry.status = .skipped
                entry.message = reason.explanation
                report.skipped.append(entry)
            } else {
                do {
                    let destination = try trash.moveToTrash(item.request.candidate.url)
                    entry.status = .movedToTrash
                    entry.trashPath = destination?.path
                    report.moved.append(entry)
                    operation.movedBytes += candidate.allocatedBytes
                } catch {
                    entry.status = .failed
                    entry.message = TrashServiceError.from(error).localizedDescription
                    report.failed.append(entry)
                }
            }
            entry.updatedAt = Date()
            try? await journal.upsertEntry(entry)
            progress(index + 1, plan.items.count)
        }

        operation.finishedAt = Date()
        if !dryRun && operation.state != .cancelled {
            operation.state = report.failed.isEmpty && report.skipped.isEmpty ? .completed : .completedWithIssues
        }
        report.operation = operation
        try? await journal.updateOperation(operation)
        return report
    }

    /// Moves a trashed item back to where it was.
    public func restore(_ entry: CleanupJournalEntry) async -> Result<CleanupJournalEntry, TrashServiceError> {
        guard entry.status == .movedToTrash, let trashPath = entry.trashPath else {
            return .failure(.itemMissingFromTrash)
        }
        guard fileSystem.facts(atPath: trashPath).exists else { return .failure(.itemMissingFromTrash) }
        // An unreadable original location is left to the move itself, which never overwrites.
        let original = fileSystem.facts(atPath: entry.originalPath)
        guard !(original.exists && original.isAccessible) else { return .failure(.destinationExists) }
        do {
            try trash.restore(from: URL(fileURLWithPath: trashPath), to: URL(fileURLWithPath: entry.originalPath))
        } catch {
            return .failure(TrashServiceError.from(error))
        }
        var restored = entry
        restored.status = .restored
        restored.message = L10n.string("cleanup.restored", "Moved back to its original location.")
        restored.updatedAt = Date()
        try? await journal.upsertEntry(restored)
        return .success(restored)
    }

    /// Resolves journal entries left `pending` by an operation that did not finish (for example a crash).
    public func recoverInterruptedOperations() async -> JournalRecoveryReport {
        var report = JournalRecoveryReport(interruptedOperations: 0, notMoved: [], needsVerification: [])
        let operations = (try? await journal.operations(limit: 200)) ?? []
        for var operation in operations where operation.state == .running {
            operation.state = .interrupted
            operation.finishedAt = operation.finishedAt ?? Date()
            try? await journal.updateOperation(operation)
            report.interruptedOperations += 1
        }
        let pending = (try? await journal.entries(status: .pending)) ?? []
        for var entry in pending {
            if fileSystem.facts(atPath: entry.originalPath).exists {
                entry.status = .skipped
                entry.message = L10n.string("cleanup.recovery.notMoved", "Not moved: OriginLens stopped before moving this item. It is still in its original location.")
                report.notMoved.append(entry)
            } else {
                entry.status = .needsVerification
                entry.message = L10n.string("cleanup.recovery.verify", "OriginLens stopped while moving this item. It is no longer at its original location; check the Trash.")
                report.needsVerification.append(entry)
            }
            entry.updatedAt = Date()
            try? await journal.upsertEntry(entry)
        }
        return report
    }
}
