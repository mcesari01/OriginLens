import Foundation
import OriginLensClassification
import OriginLensCore
import OriginLensKnowledge
import OriginLensScanner
import OriginLensTestSupport
import XCTest

/// Shared scaffolding: a synthetic home folder, the real rule engine, and a knowledge provider
/// built from fixture entries. No test ever touches the real home directory or the network.
class KnowledgeTestCase: XCTestCase {
    static let home = "/Users/tester"
    let engine = ClassificationEngine(homeDirectory: URL(fileURLWithPath: KnowledgeTestCase.home))
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let systemVersion = "15.4.0"

    func context(
        _ relativePath: String,
        kind: NodeKind = .directory,
        flags extra: NodeFlags = [],
        modifiedDaysAgo: Double? = 120,
        size: Int64 = 200 * 1_048_576,
        absolutePath: String? = nil
    ) -> ClassificationContext {
        var flags: NodeFlags = kind == .file ? [] : [.directory]
        flags.formUnion(extra)
        let path = absolutePath ?? (Self.home + "/" + relativePath)
        let modified = modifiedDaysAgo.map { now.addingTimeInterval(-$0 * 86_400) }
        return ClassificationContext(
            location: engine.location(for: path), kind: kind, flags: flags, logicalSize: size,
            allocatedSize: size, modified: modified, newestModified: kind == .file ? nil : modified
        )
    }

    func provider(
        _ entries: [KnowledgeEntry],
        feedback: FeedbackSnapshot = .empty,
        systemVersion: String? = nil
    ) -> KnowledgeBaseClassificationProvider {
        KnowledgeBaseClassificationProvider(
            base: KnowledgeFixtures.base(entries, now: now),
            feedback: feedback,
            systemVersion: systemVersion ?? self.systemVersion,
            homeDirectory: Self.home
        )
    }

    /// Runs the full stage-2 pipeline: deterministic rules, then the knowledge phase, then the guard.
    func explain(
        _ context: ClassificationContext,
        entries: [KnowledgeEntry],
        inventory: (any ApplicationInventory)? = nil,
        feedback: FeedbackSnapshot = .empty,
        systemVersion: String? = nil
    ) -> ClassificationResult {
        let builder = NodeContextBuilder(
            classifier: engine,
            refiner: provider(entries, feedback: feedback, systemVersion: systemVersion)
        )
        return builder.explain(context, inventory: inventory, now: now)
    }

    func baseline(_ context: ClassificationContext, inventory: (any ApplicationInventory)? = nil) -> ClassificationResult {
        engine.explain(context, inventory: inventory, now: now)
    }
}
