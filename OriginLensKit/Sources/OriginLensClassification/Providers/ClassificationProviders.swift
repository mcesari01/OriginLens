import Foundation
import OriginLensCore

/// Anything that can classify a node. The heuristic provider is authoritative for safety decisions;
/// other providers can only assist (see `SafetyGuard`).
public protocol ClassificationProvider: Sendable {
    var identifier: String { get }
    func classify(_ context: ClassificationContext) async throws -> ClassificationResult
}

public enum ClassificationProviderError: Error, LocalizedError, Equatable {
    case disabled
    case consentRequired
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .disabled:
            L10n.string("provider.disabled", "This way of explaining items is turned off.")
        case .consentRequired:
            L10n.string("provider.consent", "This needs your explicit consent before any information can leave this Mac.")
        case .unavailable(let reason):
            reason
        }
    }
}

/// Deterministic rules. Works fully offline and is the default, authoritative provider.
public struct HeuristicClassificationProvider: ClassificationProvider {
    public let identifier = "heuristic"
    public let engine: ClassificationEngine
    public let inventory: (any ApplicationInventory)?
    private let now: @Sendable () -> Date

    public init(engine: ClassificationEngine, inventory: (any ApplicationInventory)?, now: @escaping @Sendable () -> Date = { Date() }) {
        self.engine = engine
        self.inventory = inventory
        self.now = now
    }

    public func classify(_ context: ClassificationContext) async throws -> ClassificationResult {
        engine.explain(context, inventory: inventory, now: now())
    }
}

/// Integration point for an on-device Core ML / Create ML model.
///
/// Intended uses: categorising ambiguous paths, recognising app ownership, ranking suggestions.
/// No model ships with this version, so the provider reports itself as unavailable. When a model is added it
/// must only read `ClassificationContext` metadata (never file contents) and its output goes through `SafetyGuard`.
public struct LocalMLClassificationProvider: ClassificationProvider {
    public let identifier = "local-ml"
    public let isEnabled: Bool
    public let modelURL: URL?

    public init(isEnabled: Bool, modelURL: URL? = nil) {
        self.isEnabled = isEnabled
        self.modelURL = modelURL
    }

    public func classify(_ context: ClassificationContext) async throws -> ClassificationResult {
        guard isEnabled else { throw ClassificationProviderError.disabled }
        guard let modelURL, FileManager.default.fileExists(atPath: modelURL.path) else {
            throw ClassificationProviderError.unavailable(
                L10n.string("provider.localML.unavailable", "No on-device model is installed. OriginLens uses its built-in rules instead.")
            )
        }
        throw ClassificationProviderError.unavailable(
            L10n.string("provider.localML.notImplemented", "On-device model inference is not available in this version.")
        )
    }
}

/// Placeholder for an optional remote language-model provider. Disabled by default.
///
/// Privacy contract (enforced here, before any future network code):
/// - requires `remoteProviderEnabled` and a recorded consent date;
/// - only `redactedPayload(for:)` may be sent — never file contents;
/// - failures fall back to the heuristic result.
public struct RemoteLLMClassificationProvider: ClassificationProvider {
    public let identifier = "remote-llm"
    public let settings: IntelligenceSettings
    public let homeDirectory: String

    public init(settings: IntelligenceSettings, homeDirectory: String = SystemPaths.realHomeDirectory.path) {
        self.settings = settings
        self.homeDirectory = homeDirectory
    }

    public func classify(_ context: ClassificationContext) async throws -> ClassificationResult {
        guard settings.remoteProviderEnabled else { throw ClassificationProviderError.disabled }
        guard settings.remoteConsentGrantedAt != nil else { throw ClassificationProviderError.consentRequired }
        throw ClassificationProviderError.unavailable(
            L10n.string("provider.remote.notImplemented", "Remote classification is not available in this version. No data was sent.")
        )
    }

    /// Exactly what would leave the device for one item. Shown to users in Settings › Privacy.
    public func redactedPayload(for context: ClassificationContext) -> [String: String] {
        var payload: [String: String] = [
            "kind": context.kind.rawValue,
            "extension": context.fileExtension,
            "sizeBucket": Self.sizeBucket(context.allocatedSize),
        ]
        if settings.redactPathsForRemote {
            payload["location"] = OriginLensLog.redact(context.path, homeDirectory: homeDirectory)
        } else {
            payload["location"] = context.path
        }
        return payload
    }

    static func sizeBucket(_ bytes: Int64) -> String {
        switch bytes {
        case ..<1_048_576: "<1 MB"
        case ..<104_857_600: "1–100 MB"
        case ..<1_073_741_824: "100 MB–1 GB"
        default: ">1 GB"
        }
    }
}

/// Merges assistive provider output into an authoritative result without ever weakening safety.
public enum SafetyGuard {
    public static func merge(authoritative: ClassificationResult, assistive: ClassificationResult) -> ClassificationResult {
        // Safety and actions can only get stricter.
        var safety = authoritative.safetyLevel.stricter(assistive.safetyLevel)
        var category = authoritative.category
        var categoryPath = authoritative.categoryPath
        if authoritative.category == .unknown && assistive.category != .unknown {
            // Assistants may name what an unknown item probably is, but it still requires review.
            category = assistive.category
            categoryPath = assistive.categoryPath
            safety = safety.stricter(.reviewRequired)
        }
        let action = assistive.recommendedAction.permissiveness < authoritative.recommendedAction.permissiveness
            ? assistive.recommendedAction : authoritative.recommendedAction
        let note = Evidence(
            kind: .provider,
            summary: L10n.format("evidence.provider", "Additional assessment from %@: %@", assistive.providerIdentifier, assistive.explanation)
        )
        return ClassificationResult(
            category: category,
            categoryPath: categoryPath,
            safetyLevel: safety,
            confidence: authoritative.confidence,
            riskScore: max(authoritative.riskScore, assistive.riskScore),
            explanation: authoritative.explanation,
            evidence: authoritative.evidence + [note],
            recommendedAction: action,
            origin: authoritative.origin ?? assistive.origin,
            ruleIdentifier: authoritative.ruleIdentifier,
            isReproducible: authoritative.isReproducible && assistive.isReproducible,
            providerIdentifier: authoritative.providerIdentifier,
            appearsActivelyUsed: authoritative.appearsActivelyUsed || assistive.appearsActivelyUsed,
            sourceReferences: authoritative.sourceReferences,
            knowledgeEntryID: authoritative.knowledgeEntryID,
            evidenceTier: authoritative.evidenceTier,
            lastVerifiedAt: authoritative.lastVerifiedAt,
            knowledge: authoritative.knowledge
        )
    }
}

/// Runs the authoritative heuristic provider, then lets enabled assistants add information.
public struct ClassificationCoordinator: Sendable {
    public let heuristic: HeuristicClassificationProvider
    public let assistants: [any ClassificationProvider]

    public init(heuristic: HeuristicClassificationProvider, assistants: [any ClassificationProvider] = []) {
        self.heuristic = heuristic
        self.assistants = assistants
    }

    public func classify(_ context: ClassificationContext, now: Date = Date()) async -> ClassificationResult {
        var result = heuristic.engine.explain(context, inventory: heuristic.inventory, now: now)
        for assistant in assistants {
            // Refiners (such as the community-knowledge layer) add to the result that already exists;
            // their output is constrained by the same guard that protects every other path.
            if let refiner = assistant as? any ClassificationRefiner {
                let refined = refiner.refine(result, context: context, inventory: heuristic.inventory, now: now)
                result = SafetyGuard.constrainRefinement(baseline: result, refined: refined)
                continue
            }
            do {
                let suggestion = try await assistant.classify(context)
                result = SafetyGuard.merge(authoritative: result, assistive: suggestion)
            } catch {
                // Assistants are optional; failures never change the heuristic result.
                OriginLensLog.classification.debug("Assistant \(assistant.identifier, privacy: .public) unavailable: \(error.localizedDescription, privacy: .public)")
            }
        }
        return result
    }
}
