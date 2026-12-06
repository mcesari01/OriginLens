import Foundation

/// One sentence about what actually happens if the item is removed.
///
/// This is presentation copy, not a decision: it reads facts the classification already established —
/// what kind of content the location holds, whether it is reproducible, which app owns it — and says what
/// the reader would notice afterwards. It never asserts what is *not* lost, because only the safety level
/// and the evidence behind it can support a claim like that.
public enum ConsequenceSummary {
    public static func text(for result: ClassificationResult) -> String {
        if result.safetyLevel == .protected {
            return L10n.string("consequence.protected", "OriginLens will not offer it for removal.")
        }
        if let kind = result.knowledge?.primaryMatch?.entry.contentKind {
            return text(for: kind, owner: result.origin)
        }
        return fallback(for: result)
    }

    /// Documented locations get the specific consequence their content kind implies.
    static func text(for kind: KnowledgeContentKind, owner: String?) -> String {
        switch kind {
        case .cache:
            if let owner {
                return L10n.format("consequence.cache.owner", "%@ rebuilds it when it needs it again, so the next launch may be slower.", owner)
            }
            return L10n.string("consequence.cache", "It is rebuilt when it is needed again, so the next launch may be slower.")
        case .temporaryData:
            return L10n.string("consequence.temporary", "Working files that are recreated as they are needed.")
        case .generatedOutput:
            return L10n.string("consequence.generated", "It can be produced again by running the build, download or index that made it.")
        case .logs:
            return L10n.string("consequence.logs", "Past diagnostic records are gone; new ones are written as they are needed.")
        case .applicationSupport:
            if let owner {
                return L10n.format("consequence.appSupport.owner", "%@ may lose data it keeps here and behave as if freshly installed.", owner)
            }
            return L10n.string("consequence.appSupport", "The app may lose data it keeps here and behave as if freshly installed.")
        case .settings:
            if let owner {
                return L10n.format("consequence.settings.owner", "%@ goes back to its default settings.", owner)
            }
            return L10n.string("consequence.settings", "The app goes back to its default settings.")
        case .userData:
            return L10n.string("consequence.userData", "Content you created can be lost; it cannot be downloaded again.")
        case .mixed:
            return L10n.string("consequence.mixed", "This holds disposable and important data together, so what is lost depends on what is inside.")
        }
    }

    /// Without a documented description, the consequence follows what the rules established.
    static func fallback(for result: ClassificationResult) -> String {
        switch result.safetyLevel {
        case .safe, .lowRisk:
            if result.isReproducible {
                if let owner = result.origin {
                    return L10n.format("consequence.reproducible.owner", "%@ recreates it when it needs it again.", owner)
                }
                return L10n.string("consequence.reproducible", "It is recreated when it is needed again.")
            }
            return result.safetyLevel.summary
        case .reviewRequired, .unknown:
            return L10n.string("consequence.review", "OriginLens cannot tell what is inside, so check it before removing it.")
        case .highRisk:
            return L10n.string("consequence.highRisk", "It may hold data or settings you would have to recreate by hand.")
        case .protected:
            return L10n.string("consequence.protected", "OriginLens will not offer it for removal.")
        }
    }
}
