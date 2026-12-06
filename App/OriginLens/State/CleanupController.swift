import Foundation
import Observation
import OriginLensCleanup
import OriginLensCore
import OriginLensScanner

/// The cleanup review basket, dry run, execution, results and history.
@MainActor
@Observable
final class CleanupController {
    private(set) var requests: [CleanupRequestItem] = []
    var confirmedHighRiskIDs: Set<String> = [] {
        didSet { refreshPlan() }
    }
    private(set) var plan: CleanupPlan?
    private(set) var dryRunReport: CleanupReport?
    private(set) var lastReport: CleanupReport?
    private(set) var isExecuting = false
    private(set) var executionProgress: (completed: Int, total: Int)?
    private(set) var recovery: JournalRecoveryReport?
    private(set) var operations: [CleanupOperation] = []
    private(set) var entriesByOperation: [UUID: [CleanupJournalEntry]] = [:]
    private(set) var restoreMessages: [UUID: String] = [:]
    var isConfirmed = false

    private let coordinator: CleanupCoordinator
    private let journal: any CleanupJournalRepository
    let trashFolder: URL
    var onItemsRemoved: (([String]) -> Void)?
    var onItemsRestored: (() -> Void)?
    /// The groups of the latest duplicate analysis: however a copy was added, one copy of each is always kept.
    var duplicateGroups: () -> [DuplicateGroup] = { [] }

    init(environment: AppEnvironment) {
        journal = environment.journalRepository
        trashFolder = environment.trash.trashFolderURL
        let planner = CleanupPlanner(policy: environment.classifier.policy)
        coordinator = CleanupCoordinator(planner: planner, trash: environment.trash, journal: environment.journalRepository)
    }

    var count: Int { requests.count }

    func contains(path: String) -> Bool {
        requests.contains { $0.path == PathUtilities.standardized(path) }
    }

    func add(_ candidate: CleanupCandidate, tree: ScanTree?, scanRoot: String, duplicateCopyCount: Int? = nil) {
        guard !contains(path: candidate.url.path), candidate.safetyLevel != .protected else { return }
        let identifier = candidate.nodeID.flatMap { id in tree?.read { $0.contains(id) ? $0.fileIdentifier(of: id) : nil } }
        requests.append(CleanupRequestItem(
            candidate: candidate, expectedFileIdentifier: identifier, scanRootPath: scanRoot,
            duplicateGroupID: candidate.duplicateGroupID, duplicateCopyCount: duplicateCopyCount
        ))
        invalidateResults()
    }

    func remove(path: String) {
        let standardized = PathUtilities.standardized(path)
        requests.removeAll { $0.path == standardized }
        confirmedHighRiskIDs.remove(standardized)
        invalidateResults()
    }

    func clear() {
        requests.removeAll()
        confirmedHighRiskIDs.removeAll()
        invalidateResults()
    }

    private func invalidateResults() {
        dryRunReport = nil
        isConfirmed = false
        refreshPlan()
    }

    func refreshPlan() {
        let planner = coordinator.planner
        let requests = requests
        let confirmed = confirmedHighRiskIDs
        guard !requests.isEmpty else {
            plan = nil
            return
        }
        plan = planner.plan(requests, confirmedHighRiskIDs: confirmed, duplicateGroups: duplicateGroups())
    }

    func runDryRun() async {
        refreshPlan()
        guard let plan else { return }
        dryRunReport = await coordinator.execute(plan, dryRun: true, confirmedHighRiskIDs: confirmedHighRiskIDs)
        Announcer.announce(String(localized: "Dry run finished. \(Plural.items(plan.items.count)) would be moved to the Trash."))
        await loadHistory()
    }

    /// Moves the planned items to the Trash. Requires explicit confirmation.
    func execute() async {
        refreshPlan()
        guard isConfirmed, let plan, !plan.items.isEmpty, !isExecuting else { return }
        isExecuting = true
        executionProgress = (0, plan.items.count)
        let report = await coordinator.execute(plan, dryRun: false, confirmedHighRiskIDs: confirmedHighRiskIDs) { completed, total in
            Task { @MainActor [weak self] in self?.executionProgress = (completed, total) }
        }
        lastReport = report
        isExecuting = false
        executionProgress = nil
        isConfirmed = false
        dryRunReport = nil
        let movedPaths = report.moved.map(\.originalPath)
        let handled = Set(movedPaths + report.plannedSkips.filter { $0.reason == .notFound }.map(\.request.path))
        requests.removeAll { handled.contains($0.path) }
        confirmedHighRiskIDs.subtract(handled)
        refreshPlan()
        onItemsRemoved?(movedPaths)
        Announcer.announce(String(localized: "\(Plural.items(report.moved.count)) moved to the Trash. \(report.failed.count) failed."))
        await loadHistory()
    }

    func dismissReport() {
        lastReport = nil
    }

    func restore(_ entry: CleanupJournalEntry) async {
        switch await coordinator.restore(entry) {
        case .success:
            restoreMessages[entry.id] = String(localized: "Restored to its original location.")
            onItemsRestored?()
        case .failure(let error):
            restoreMessages[entry.id] = error.localizedDescription
        }
        await loadHistory()
        if let report = lastReport {
            lastReport = CleanupReport(
                operation: report.operation,
                moved: report.moved.map { moved in entriesByOperation[report.operation.id]?.first { $0.id == moved.id } ?? moved },
                simulated: report.simulated, skipped: report.skipped, failed: report.failed, plannedSkips: report.plannedSkips,
                journalError: report.journalError
            )
        }
    }

    func restoreAll(in report: CleanupReport) async {
        for entry in report.moved where entry.status == .movedToTrash {
            await restore(entry)
        }
    }

    func recoverInterruptedOperations() async {
        let report = await coordinator.recoverInterruptedOperations()
        recovery = report.isEmpty ? nil : report
        await loadHistory()
    }

    /// After the saved data was erased: the journal is gone, so nothing from earlier cleanups can be put back from
    /// OriginLens any more, and nothing on screen may still offer it.
    func forgetErasedHistory() async {
        lastReport = nil
        recovery = nil
        restoreMessages = [:]
        await loadHistory()
    }

    func loadHistory() async {
        let operations = (try? await journal.operations(limit: 100)) ?? []
        var entries: [UUID: [CleanupJournalEntry]] = [:]
        for operation in operations.prefix(30) {
            entries[operation.id] = (try? await journal.entries(operationID: operation.id)) ?? []
        }
        self.operations = operations
        entriesByOperation = entries
    }
}
