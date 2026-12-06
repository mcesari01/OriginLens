import Foundation
import Observation
import OriginLensClassification
import OriginLensCore
import OriginLensScanner

/// Opt-in duplicate analysis.
@MainActor
@Observable
final class DuplicatesController {
    enum Phase: Equatable {
        case idle
        case running(DuplicateScanProgress)
        case finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var groups: [DuplicateGroup] = [] {
        didSet { onGroupsChanged?() }
    }
    /// Called when the groups change, so a review holding some of the copies is checked again.
    var onGroupsChanged: (() -> Void)?
    private var task: Task<Void, Never>?
    private let hashCache: any FileHashCacheRepository
    private let catalog: RuleCatalog

    init(hashCache: any FileHashCacheRepository, catalog: RuleCatalog) {
        self.hashCache = hashCache
        self.catalog = catalog
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    var reclaimableBytes: Int64 { groups.reduce(0) { $0 + $1.reclaimableBytes } }

    func start(tree: ScanTree, options: DuplicateScanOptions) {
        guard !isRunning else { return }
        phase = .running(DuplicateScanProgress(stage: .groupingBySize))
        let detector = DuplicateDetector(hashCache: hashCache, options: options)
        let catalog = catalog
        let reportProgress: @Sendable (DuplicateScanProgress) -> Void = { [weak self] progress in
            Task { @MainActor in
                guard let self, case .running = self.phase else { return }
                self.phase = .running(progress)
            }
        }
        task = Task { [weak self] in
            do {
                let groups = try await Task.detached(priority: .userInitiated) {
                    let files = DuplicateDetector.candidateFiles(in: tree, catalog: catalog, options: options)
                    return try await detector.findDuplicates(among: files, progress: reportProgress)
                }.value
                guard let self else { return }
                self.groups = groups
                self.phase = .finished
                Announcer.announce(String(localized: "Duplicate analysis finished. \(groups.count) groups found."))
            } catch {
                guard let self else { return }
                self.phase = error is CancellationError || error is DuplicateDetectionError ? .idle : .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = groups.isEmpty ? .idle : .finished
    }

    func reset() {
        cancel()
        groups = []
        phase = .idle
    }

    /// The copy OriginLens suggests keeping: outside Downloads and app bundles if possible, otherwise the oldest.
    func suggestedKeep(in group: DuplicateGroup) -> DuplicateCopy? {
        let preferred = group.copies.filter { !$0.isInSensitiveLocation && !$0.url.path.contains("/Downloads/") && !$0.url.path.contains("/.Trash/") }
        let pool = preferred.isEmpty ? group.copies : preferred
        return pool.min { ($0.modifiedAt ?? .distantFuture) < ($1.modifiedAt ?? .distantFuture) }
    }

    func candidate(for copy: DuplicateCopy, in group: DuplicateGroup) -> CleanupCandidate {
        let others = group.copies.filter { $0.id != copy.id }.map { $0.url.path }
        var evidence = [
            Evidence(kind: .heuristic, summary: String(localized: "Byte-for-byte identical to \(others.count) other copies (SHA-256 \(String(group.id.prefix(12)))…)."), confidenceImpact: 0.1),
        ]
        evidence += others.prefix(5).map { Evidence(kind: .location, summary: String(localized: "Other copy: \($0)")) }
        if copy.isInSensitiveLocation {
            evidence.append(Evidence(kind: .packageStructure, summary: String(localized: "This copy is inside an app bundle or package-managed folder; tools may expect it to be there."), riskImpact: 0.3))
        }
        let safety: SafetyLevel = copy.isInSensitiveLocation ? .highRisk : .reviewRequired
        let classification = ClassificationResult(
            category: .duplicates,
            categoryPath: [FileCategory.duplicates.title],
            safetyLevel: safety,
            confidence: 0.99,
            riskScore: copy.isInSensitiveLocation ? 0.8 : 0.45,
            explanation: String(localized: "An identical copy of this file exists elsewhere. Removing one copy frees space, but check that you keep the copy in the place you expect to find it.") + " " + group.recommendation,
            evidence: evidence,
            recommendedAction: .review,
            origin: nil,
            ruleIdentifier: "duplicates.content-hash",
            isReproducible: false
        )
        return CleanupCandidate(
            nodeID: copy.nodeID, url: copy.url, name: copy.url.lastPathComponent, kind: .file,
            allocatedBytes: copy.allocatedBytes, logicalBytes: copy.logicalBytes, classification: classification,
            group: .duplicates, modifiedAt: copy.modifiedAt, accessedAt: nil, appearsActivelyUsed: false,
            duplicateGroupID: group.id
        )
    }
}
