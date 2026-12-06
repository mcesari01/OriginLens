import Foundation
import Observation
import OriginLensClassification
import OriginLensCore
import OriginLensScanner

/// Owns the current scan: preparation, live progress, cancellation, rescans and restoring the last session.
@MainActor
@Observable
final class ScanController {
    enum Phase: Equatable {
        case idle
        case scanning
        case finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var progress: ScanProgress?
    private(set) var session: ScanSession?
    private(set) var tree: ScanTree?
    private(set) var issues: [ScanIssue] = []
    /// Increments when the tree changed enough for views to refresh (throttled while scanning).
    private(set) var treeRevision = 0
    private(set) var persistenceWarning: String?
    private(set) var interruptedSessionsRecovered = 0
    private(set) var isRescanning = false

    private let coordinator: ScanCoordinator
    private let repository: any ScanSessionRepository
    private var currentRun: ScanRun?
    private var pollingTask: Task<Void, Never>?
    var onResultsChanged: (() -> Void)?

    init(environment: AppEnvironment) {
        repository = environment.scanRepository
        coordinator = ScanCoordinator(
            repository: environment.scanRepository,
            classifier: environment.classifier,
            enumerator: environment.enumerator,
            metadata: environment.metadata
        )
    }

    var isScanning: Bool { phase == .scanning }
    var hasResults: Bool { tree != nil }
    var classifier: ClassificationEngine { coordinator.classifier }

    /// Restores the most recent scan and marks scans interrupted by a previous quit or crash.
    func loadLastSession() async {
        do {
            interruptedSessionsRecovered = try await repository.recoverInterruptedSessions()
            guard let latest = try await repository.sessions(limit: 1).first else { return }
            let coordinator = coordinator
            let restored = try await Task.detached(priority: .userInitiated) {
                try await coordinator.restore(sessionID: latest.id)
            }.value
            guard let restored, phase == .idle else { return }
            session = restored.session
            tree = restored.tree
            issues = restored.issues
            phase = .finished
            treeRevision += 1
            onResultsChanged?()
        } catch {
            persistenceWarning = error.localizedDescription
        }
    }

    func startScan(scope: ScanScope) async {
        guard !isScanning else { return }
        phase = .scanning
        progress = ScanProgress(currentPath: scope.rootPath)
        persistenceWarning = nil
        Announcer.announce(String(localized: "Scanning \(scope.displayName)"))
        do {
            let previous = try? await repository.sessions(limit: 10).first { $0.scope.rootPath == scope.rootPath && $0.state == .completed }
            let run = try await coordinator.prepare(scope: scope, previousSummary: previous?.summary)
            currentRun = run
            session = run.initialSession
            tree = run.tree
            issues = []
            treeRevision += 1
            onResultsChanged?()
            startPolling(run)
            let result = await Task.detached(priority: .userInitiated) { await run.execute() }.value
            finish(run: run, result: result)
            try? await repository.pruneNodeData(keepingLatest: 3)
        } catch {
            currentRun = nil
            phase = .failed(error.localizedDescription)
            Announcer.announce(error.localizedDescription)
        }
    }

    func rescan(nodeID: NodeID) async {
        guard !isScanning, let tree, let session else { return }
        do {
            let run = try coordinator.prepareRescan(of: nodeID, in: tree, session: session, existingIssues: issues)
            currentRun = run
            isRescanning = true
            phase = .scanning
            startPolling(run)
            let result = await Task.detached(priority: .userInitiated) { await run.execute() }.value
            finish(run: run, result: result)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func cancel() {
        currentRun?.cancel()
    }

    private func startPolling(_ run: ScanRun) {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            var lastGeneration: UInt64 = 0
            var lastRefresh = Date.distantPast
            while !Task.isCancelled {
                guard let self, !run.isFinished else { break }
                self.progress = run.progress()
                let generation = run.tree.generation
                // Live results: refresh heavy views at most once per second.
                if generation != lastGeneration, Date().timeIntervalSince(lastRefresh) >= 1 {
                    lastGeneration = generation
                    lastRefresh = Date()
                    self.treeRevision += 1
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    private func finish(run: ScanRun, result: ScanResult) {
        pollingTask?.cancel()
        pollingTask = nil
        currentRun = nil
        isRescanning = false
        progress = run.progress()
        session = result.session
        issues = result.issues
        persistenceWarning = result.persistenceError
        phase = .finished
        treeRevision += 1
        onResultsChanged?()
        switch result.session.state {
        case .cancelled:
            Announcer.announce(String(localized: "Scan cancelled. Partial results are shown."))
        default:
            Announcer.announce(String(localized: "Scan complete. \(ByteFormatting.string(result.session.summary.allocatedBytes)) analyzed."))
        }
    }

    /// Updates results after items were moved to the Trash.
    func markRemoved(paths: [String]) {
        guard let tree else { return }
        for path in paths {
            if let id = tree.nodeID(forPath: path) {
                tree.markRemoved(id)
            }
        }
        if var session {
            session.summary = tree.summary(issueCount: session.summary.issueCount, issueCounts: session.summary.issueCounts)
            self.session = session
            let repository = repository
            let rows = tree.drainChangedNodes()
            Task.detached(priority: .utility) {
                try? await repository.upsertNodes(rows, sessionID: session.id)
                try? await repository.updateSession(session)
            }
        }
        treeRevision += 1
    }

    func dismissError() {
        if case .failed = phase {
            phase = tree == nil ? .idle : .finished
        }
    }
}
