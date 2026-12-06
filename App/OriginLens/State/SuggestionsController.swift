import Foundation
import Observation
import OriginLensClassification
import OriginLensCore
import OriginLensScanner

enum SuggestionSortOrder: String, CaseIterable, Identifiable {
    case reclaimable
    case risk
    case confidence
    case category
    case modified

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reclaimable: String(localized: "Reclaimable Size")
        case .risk: String(localized: "Risk")
        case .confidence: String(localized: "Confidence")
        case .category: String(localized: "Category")
        case .modified: String(localized: "Last Modified")
        }
    }
}

/// Cleanup suggestions derived from the current scan (and optional duplicate analysis).
@MainActor
@Observable
final class SuggestionsController {
    private(set) var candidates: [CleanupCandidate] = []
    private(set) var duplicateCandidates: [CleanupCandidate] = []
    private(set) var isComputing = false
    var sortOrder: SuggestionSortOrder = .reclaimable
    var visibleGroups: Set<SuggestionGroup> = Set(SuggestionGroup.allCases)

    private let classifier: ClassificationEngine
    private let inventory: any ApplicationInventory
    /// Community-knowledge phase, replaced when the active pack or the user's feedback changes.
    var refiner: (any ClassificationRefiner)?
    private var computeTask: Task<Void, Never>?

    init(classifier: ClassificationEngine, inventory: any ApplicationInventory) {
        self.classifier = classifier
        self.inventory = inventory
    }

    var allCandidates: [CleanupCandidate] { candidates + duplicateCandidates }

    func recompute(tree: ScanTree?, settings: UserSettings) {
        computeTask?.cancel()
        guard let tree else {
            candidates = []
            return
        }
        isComputing = true
        let engine = SuggestionEngine(classifier: classifier, inventory: inventory, refiner: refiner)
        let options = SuggestionOptions(minimumSize: settings.minimumSuggestionSize)
        computeTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                engine.candidates(in: tree, options: options)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.candidates = result
            self.isComputing = false
        }
    }

    func setDuplicateCandidates(_ candidates: [CleanupCandidate]) {
        duplicateCandidates = candidates
    }

    func remove(paths: Set<String>) {
        candidates.removeAll { paths.contains($0.url.path) }
        duplicateCandidates.removeAll { paths.contains($0.url.path) }
    }

    func candidates(in group: SuggestionGroup) -> [CleanupCandidate] {
        sorted(allCandidates.filter { $0.group == group })
    }

    func sorted(_ items: [CleanupCandidate]) -> [CleanupCandidate] {
        switch sortOrder {
        case .reclaimable:
            items.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
        case .risk:
            items.sorted { ($0.classification.riskScore, $1.reclaimableBytes) < ($1.classification.riskScore, $0.reclaimableBytes) }
        case .confidence:
            items.sorted { $0.classification.confidence > $1.classification.confidence }
        case .category:
            items.sorted { ($0.category.title, $1.reclaimableBytes) < ($1.category.title, $0.reclaimableBytes) }
        case .modified:
            items.sorted { ($0.modifiedAt ?? .distantFuture) < ($1.modifiedAt ?? .distantFuture) }
        }
    }

    /// Groups that count towards "suggested cleanup": regenerable data and review items, never important or unknown items.
    static let reclaimableGroups: Set<SuggestionGroup> = [.safeCleanup, .reviewRecommended, .developerArtifacts, .duplicates]

    var suggestedReclaimableBytes: Int64 {
        SuggestionEngine.nonOverlappingBytes(of: allCandidates.filter { Self.reclaimableGroups.contains($0.group) })
    }

    var safeReclaimableBytes: Int64 {
        SuggestionEngine.nonOverlappingBytes(of: allCandidates.filter { $0.group == .safeCleanup || ($0.group == .developerArtifacts && $0.safetyLevel <= .lowRisk) })
    }

    var reviewItemCount: Int {
        allCandidates.filter { $0.safetyLevel >= .reviewRequired }.count
    }

    func bytes(in group: SuggestionGroup) -> Int64 {
        SuggestionEngine.nonOverlappingBytes(of: allCandidates.filter { $0.group == group })
    }
}
