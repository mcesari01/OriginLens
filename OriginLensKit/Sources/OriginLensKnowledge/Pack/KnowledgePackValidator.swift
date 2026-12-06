import Foundation
import OriginLensClassification
import OriginLensCore

/// One problem found in a knowledge pack.
public struct KnowledgeValidationIssue: Sendable, Hashable, Identifiable, Codable {
    public enum Severity: String, Sendable, Hashable, Codable {
        /// The pack (or the entry) must not be used.
        case error
        /// Usable, but a curator should look at it.
        case warning
    }

    public enum Code: String, Sendable, Hashable, Codable {
        case unsupportedFormatVersion
        case invalidPackMetadata
        case duplicateEntryIdentifier
        case invalidPattern
        case emptyText
        case textTooLong
        case invalidConfidence
        case draftEntryInPack
        case missingSources
        case missingAttribution
        case missingLicense
        case insecureSourceURL
        case computedTierOnSource
        case redditSourceMustBeLinkOnly
        case duplicateSourceURL
        case inconsistentSourceIdentifier
        case futureDate
        case tooPermissiveForEvidence
        case tooPermissiveForContentKind
        case unparsableVersionRequirement
        case staleEntry
        case linkOnlyEvidenceOnly
        case overlappingContradictoryEntries
    }

    public let severity: Severity
    public let code: Code
    public let entryID: UUID?
    public let message: String

    public init(severity: Severity, code: Code, entryID: UUID? = nil, message: String) {
        self.severity = severity
        self.code = code
        self.entryID = entryID
        self.message = message
    }

    public var id: String { "\(code.rawValue)|\(entryID?.uuidString ?? "-")|\(message)" }
}

/// Checks that a pack is well formed, attributed, and never claims more than its sources allow.
///
/// The same validator runs in three places: in the pipeline before a pack is published, when a
/// signed pack is installed, and when the bundled pack is loaded — so a bad pack can never reach a
/// classification.
public enum KnowledgePackValidator {
    /// Summaries must stay short: OriginLens stores original summaries, never copied passages.
    public static let maximumSummaryLength = 400
    public static let maximumConditionLength = 240

    /// Hosts whose content may only be linked to, never reused (see `docs/COMMUNITY_SOURCE_POLICY.md`).
    static let linkOnlyHosts: Set<String> = ["reddit.com", "redd.it", "old.reddit.com", "np.reddit.com"]
    /// Hosts whose content is published under a Creative Commons licence that requires attribution.
    static let creativeCommonsHosts: Set<String> = [
        "stackoverflow.com", "superuser.com", "askubuntu.com", "serverfault.com",
        "apple.stackexchange.com", "unix.stackexchange.com", "stackexchange.com", "meta.stackexchange.com",
    ]

    public static func validate(_ pack: KnowledgePack, now: Date = Date()) -> [KnowledgeValidationIssue] {
        var issues: [KnowledgeValidationIssue] = []

        if pack.formatVersion != KnowledgePack.supportedFormatVersion {
            issues.append(.init(
                severity: .error, code: .unsupportedFormatVersion,
                message: "Pack format version \(pack.formatVersion) is not supported (expected \(KnowledgePack.supportedFormatVersion))."
            ))
        }
        if pack.identifier.isEmpty || pack.title.isEmpty || pack.version < 0 {
            issues.append(.init(severity: .error, code: .invalidPackMetadata, message: "The pack needs an identifier, a title and a version."))
        }
        if pack.createdAt > now.addingTimeInterval(86_400) {
            issues.append(.init(severity: .error, code: .futureDate, message: "The pack creation date is in the future."))
        }

        var seenEntryIDs = Set<UUID>()
        var sourceByID: [UUID: SourceReference] = [:]
        var sourceIDByURL: [String: UUID] = [:]

        for entry in pack.entries {
            let id = entry.id
            if !seenEntryIDs.insert(id).inserted {
                issues.append(.init(severity: .error, code: .duplicateEntryIdentifier, entryID: id, message: "Two entries share the identifier \(id)."))
            }
            issues += validate(entry: entry, now: now)

            for source in entry.sources {
                if let existing = sourceByID[source.id], existing != source {
                    issues.append(.init(
                        severity: .error, code: .inconsistentSourceIdentifier, entryID: id,
                        message: "Source \(source.id) is used with different contents in more than one entry."
                    ))
                }
                sourceByID[source.id] = source
                let canonical = source.canonicalIdentity
                if let existing = sourceIDByURL[canonical], existing != source.id {
                    // Citing a question and one of its answers is legitimate, but the two links are
                    // one discussion: they count as a single independent source.
                    issues.append(.init(
                        severity: .warning, code: .duplicateSourceURL, entryID: id,
                        message: "The page \(canonical) is cited more than once; it counts as one independent source."
                    ))
                }
                sourceIDByURL[canonical] = source.id
            }
        }

        issues += contradictions(in: pack)
        return issues
    }

    static func validate(entry: KnowledgeEntry, now: Date) -> [KnowledgeValidationIssue] {
        var issues: [KnowledgeValidationIssue] = []
        let id = entry.id

        if entry.pattern.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(.init(severity: .error, code: .invalidPattern, entryID: id, message: "The entry has no pattern."))
        } else if PathPattern(entry.pattern).segments.isEmpty {
            issues.append(.init(severity: .error, code: .invalidPattern, entryID: id, message: "The pattern “\(entry.pattern)” matches nothing."))
        }
        if entry.title.trimmingCharacters(in: .whitespaces).isEmpty || entry.purposeSummary.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(.init(severity: .error, code: .emptyText, entryID: id, message: "Entry “\(entry.pattern)” needs a title and a purpose summary."))
        }
        if entry.purposeSummary.count > maximumSummaryLength {
            issues.append(.init(
                severity: .error, code: .textTooLong, entryID: id,
                message: "The summary of “\(entry.title)” is \(entry.purposeSummary.count) characters; summaries are limited to \(maximumSummaryLength) so that they stay original."
            ))
        }
        for text in entry.safetyConditions + entry.contraindications where text.count > maximumConditionLength {
            issues.append(.init(
                severity: .error, code: .textTooLong, entryID: id,
                message: "A condition of “\(entry.title)” is longer than \(maximumConditionLength) characters."
            ))
        }
        if entry.confidence < 0.05 || entry.confidence > 1 {
            issues.append(.init(severity: .error, code: .invalidConfidence, entryID: id, message: "Confidence of “\(entry.title)” must be between 0.05 and 1."))
        }
        if entry.status == .draft {
            issues.append(.init(severity: .error, code: .draftEntryInPack, entryID: id, message: "Draft entry “\(entry.title)” must not be published."))
        }
        if entry.sources.isEmpty {
            issues.append(.init(
                severity: .error, code: .missingSources, entryID: id,
                message: "Entry “\(entry.title)” cites no source. Every entry must name where the information comes from."
            ))
        }
        if entry.lastVerifiedAt > now.addingTimeInterval(86_400) {
            issues.append(.init(severity: .error, code: .futureDate, entryID: id, message: "The verification date of “\(entry.title)” is in the future."))
        } else if entry.isStale(now: now) {
            issues.append(.init(
                severity: .warning, code: .staleEntry, entryID: id,
                message: "Entry “\(entry.title)” was last verified \(entry.daysSinceVerification(now: now)) days ago and should be re-checked."
            ))
        }

        // Claims may never be more permissive than the evidence or the kind of content allows.
        if entry.maximumRecommendedSafetyLevel < entry.evidenceTier.maximumDeclarableSafety {
            issues.append(.init(
                severity: .error, code: .tooPermissiveForEvidence, entryID: id,
                message: "“\(entry.title)” allows \(String(describing: entry.maximumRecommendedSafetyLevel)) but rests on \(entry.evidenceTier.rawValue); community evidence can never go below review."
            ))
        }
        if entry.maximumRecommendedSafetyLevel < entry.contentKind.maximumDeclarableSafety {
            issues.append(.init(
                severity: .error, code: .tooPermissiveForContentKind, entryID: id,
                message: "“\(entry.title)” describes \(entry.contentKind.rawValue) but allows \(String(describing: entry.maximumRecommendedSafetyLevel))."
            ))
        }

        for requirement in entry.macOSVersions + entry.applicationVersions where !isParsableVersionRequirement(requirement) {
            issues.append(.init(
                severity: .warning, code: .unparsableVersionRequirement, entryID: id,
                message: "Version requirement “\(requirement)” of “\(entry.title)” could not be understood and will be ignored."
            ))
        }

        if !entry.sources.isEmpty, entry.sources.allSatisfy({ $0.usage == .linkOnly }) {
            issues.append(.init(
                severity: .warning, code: .linkOnlyEvidenceOnly, entryID: id,
                message: "“\(entry.title)” rests only on link-only sources; OriginLens may keep the link but must not reuse their content."
            ))
        }

        for source in entry.sources {
            issues += validate(source: source, entryID: id, now: now)
        }
        return issues
    }

    static func validate(source: SourceReference, entryID: UUID, now: Date) -> [KnowledgeValidationIssue] {
        var issues: [KnowledgeValidationIssue] = []
        if !source.isSafeToOpen {
            issues.append(.init(
                severity: .error, code: .insecureSourceURL, entryID: entryID,
                message: "Source “\(source.title)” must use an https link (found \(source.url.absoluteString))."
            ))
        }
        if source.publisher.trimmingCharacters(in: .whitespaces).isEmpty || source.title.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(.init(
                severity: .error, code: .missingAttribution, entryID: entryID,
                message: "Every source needs a publisher and a title (\(source.url.absoluteString))."
            ))
        }
        if source.tier == .communityConsensus || source.tier == .modelInference {
            issues.append(.init(
                severity: .error, code: .computedTierOnSource, entryID: entryID,
                message: "“\(source.tier.rawValue)” is computed from several sources and cannot be the tier of a single source (\(source.url.absoluteString))."
            ))
        }
        if source.retrievedAt > now.addingTimeInterval(86_400) {
            issues.append(.init(severity: .error, code: .futureDate, entryID: entryID, message: "The retrieval date of “\(source.title)” is in the future."))
        }

        let host = (source.url.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "", options: .anchored)
        if linkOnlyHosts.contains(host) || host.hasSuffix(".reddit.com") {
            if source.usage != .linkOnly {
                issues.append(.init(
                    severity: .error, code: .redditSourceMustBeLinkOnly, entryID: entryID,
                    message: "Reddit sources may only be referenced as manually reviewed links (\(source.url.absoluteString))."
                ))
            }
            if source.attributionText == nil {
                issues.append(.init(
                    severity: .error, code: .missingAttribution, entryID: entryID,
                    message: "Reddit sources must record attribution text (\(source.url.absoluteString))."
                ))
            }
        }
        if creativeCommonsHosts.contains(host) {
            if source.licenseText?.localizedCaseInsensitiveContains("CC BY-SA") != true {
                issues.append(.init(
                    severity: .error, code: .missingLicense, entryID: entryID,
                    message: "Stack Exchange sources must record their Creative Commons licence (\(source.url.absoluteString))."
                ))
            }
            if source.attributionText == nil {
                issues.append(.init(
                    severity: .error, code: .missingAttribution, entryID: entryID,
                    message: "Stack Exchange sources must record attribution text (\(source.url.absoluteString))."
                ))
            }
        }
        return issues
    }

    /// Entries that describe the very same pattern but disagree about what it is.
    /// These are allowed only when the curators marked them as disputed, so the app can display the disagreement.
    static func contradictions(in pack: KnowledgePack) -> [KnowledgeValidationIssue] {
        var issues: [KnowledgeValidationIssue] = []
        let grouped = Dictionary(grouping: pack.applicableEntries) { $0.pattern.lowercased() }
        for (pattern, entries) in grouped where entries.count > 1 {
            let disposable = entries.filter { $0.contentKind.isDisposableByNature }
            let important = entries.filter { !$0.contentKind.isDisposableByNature }
            guard !disposable.isEmpty, !important.isEmpty else { continue }
            let undisputed = entries.filter { $0.status != .disputed }
            if undisputed.count == entries.count {
                issues.append(.init(
                    severity: .error, code: .overlappingContradictoryEntries, entryID: entries.first?.id,
                    message: "Entries for “\(pattern)” disagree about what the location holds. Mark them as disputed or resolve the conflict."
                ))
            }
        }
        return issues
    }

    static func isParsableVersionRequirement(_ requirement: String) -> Bool {
        let trimmed = requirement.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed == "*" { return true }
        let body = trimmed.hasSuffix("+") ? String(trimmed.dropLast()) : trimmed
        let parts = body.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !VersionRequirement.components(of: String($0)).isEmpty }) else { return false }
        return true
    }
}

extension Array where Element == KnowledgeValidationIssue {
    public var errors: [KnowledgeValidationIssue] { filter { $0.severity == .error } }
    public var warnings: [KnowledgeValidationIssue] { filter { $0.severity == .warning } }
    public var hasErrors: Bool { contains { $0.severity == .error } }
}
