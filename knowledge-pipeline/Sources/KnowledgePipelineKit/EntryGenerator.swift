import Foundation
import OriginLensCore
import OriginLensKnowledge

/// Turns curator records into knowledge entries: resolves claims to sources, applies the adapters'
/// rules, computes the evidence tier, and refuses anything that claims more than its evidence allows.
public struct EntryGenerator: Sendable {
    public let inputs: PipelineInputs
    public let adapter: SourceAdapter
    public let now: Date

    public init(inputs: PipelineInputs, now: Date = Date()) {
        self.inputs = inputs
        self.now = now
        adapter = SourceAdapter(inputs: inputs, now: now)
    }

    public struct Output: Sendable {
        public let entries: [KnowledgeEntry]
        public let issues: [PipelineIssue]
        /// Entry key → generated entry, so reviews and regression cases can refer to keys.
        public let byKey: [String: KnowledgeEntry]
    }

    public func generate() -> Output {
        var issues = adapter.duplicates()
        var references: [String: SourceReference] = [:]

        for record in inputs.sources {
            let (reference, sourceIssues) = adapter.makeReference(from: record)
            issues += sourceIssues
            if let reference { references[record.key] = reference }
        }

        var claimIssues: [PipelineIssue] = []
        for claim in inputs.claims {
            claimIssues += ContentNormalizer.check(statement: claim.statement, subject: claim.key)
            if claim.sourceKeys.isEmpty {
                claimIssues.append(.error("claim", claim.key, "a claim must name at least one source"))
            }
            for key in claim.sourceKeys where inputs.source(forKey: key) == nil {
                claimIssues.append(.error("claim", claim.key, "unknown source “\(key)”"))
            }
            if claim.reviewedBy.trimmingCharacters(in: .whitespaces).isEmpty || DateParsing.parse(claim.reviewedAt) == nil {
                claimIssues.append(.error("claim", claim.key, "a claim needs a reviewer and a review date"))
            }
        }
        issues += claimIssues

        var entries: [KnowledgeEntry] = []
        var byKey: [String: KnowledgeEntry] = [:]
        for record in inputs.entries {
            let (entry, entryIssues) = makeEntry(record, references: references)
            issues += entryIssues
            if let entry {
                entries.append(entry)
                byKey[record.key] = entry
            }
        }

        issues += ReviewLedger(inputs: inputs).check(entries: inputs.entries, claims: inputs.claims)
        issues += ConflictDetector.check(inputs: inputs, entries: byKey)
        return Output(entries: entries, issues: issues, byKey: byKey)
    }

    func makeEntry(_ record: EntryRecord, references: [String: SourceReference]) -> (KnowledgeEntry?, [PipelineIssue]) {
        var issues: [PipelineIssue] = []
        let stage = "entry"

        guard let purpose = inputs.claim(forKey: record.purposeClaim) else {
            return (nil, [.error(stage, record.key, "unknown purpose claim “\(record.purposeClaim)”")])
        }
        if purpose.stance != .supports {
            issues.append(.error(stage, record.key, "the purpose claim must be a supporting claim"))
        }
        let claimKeys = [record.purposeClaim] + (record.supportingClaims ?? [])
        var claims: [ClaimRecord] = []
        for key in claimKeys {
            guard let claim = inputs.claim(forKey: key) else {
                issues.append(.error(stage, record.key, "unknown claim “\(key)”"))
                continue
            }
            claims.append(claim)
        }

        var sources: [SourceReference] = []
        var seen = Set<UUID>()
        for claim in claims {
            for key in claim.sourceKeys {
                guard let reference = references[key] else {
                    issues.append(.error(stage, record.key, "claim “\(claim.key)” refers to source “\(key)”, which was refused"))
                    continue
                }
                if seen.insert(reference.id).inserted { sources.append(reference) }
            }
        }
        if sources.isEmpty {
            issues.append(.error(stage, record.key, "no usable source survived; the entry cannot be published"))
        }
        guard let lastVerifiedAt = DateParsing.parse(record.lastVerifiedAt) else {
            issues.append(.error(stage, record.key, "lastVerifiedAt “\(record.lastVerifiedAt)” is not a date"))
            return (nil, issues)
        }
        if claims.contains(where: { $0.stance == .contradicts }), record.status != .disputed {
            issues.append(.error(stage, record.key, "a contradicting claim is attached, so the entry must have status “disputed”"))
        }

        let entry = KnowledgeEntry(
            id: DeterministicIdentifier.uuid(for: "entry:" + record.key),
            pattern: record.pattern,
            applicationIdentifier: record.applicationIdentifier,
            category: record.category,
            purposeSummary: ContentNormalizer.normalize(purpose.statement),
            safetyConditions: (record.safetyConditions ?? []).map(ContentNormalizer.normalize),
            contraindications: (record.contraindications ?? []).map(ContentNormalizer.normalize),
            confidence: record.confidence,
            maximumRecommendedSafetyLevel: record.maximumRecommendedSafetyLevel.value,
            sources: sources.sorted { ($0.tier.priority, $0.publisher) < ($1.tier.priority, $1.publisher) },
            lastVerifiedAt: lastVerifiedAt,
            macOSVersions: record.macOSVersions ?? [],
            applicationVersions: record.applicationVersions ?? [],
            status: record.status ?? .verified,
            title: ContentNormalizer.normalize(record.title),
            contentKind: record.contentKind,
            appliesToDescendants: record.appliesToDescendants ?? false,
            creator: record.creator,
            regenerability: record.regenerability,
            requirements: record.requirements ?? []
        )

        // The app's own validator has the final word, so the pipeline can never publish something
        // the app would refuse.
        for issue in KnowledgePackValidator.validate(KnowledgePack(
            identifier: "com.example.validation", version: 1, title: "validation", createdAt: now, entries: [entry]
        ), now: now) where issue.entryID == entry.id || issue.entryID == nil {
            guard issue.code != .invalidPackMetadata else { continue }
            issues.append(PipelineIssue(
                issue.severity == .error ? .error : .warning, stage: "validator", subject: record.key, message: issue.message
            ))
        }
        return (issues.hasErrors ? nil : entry, issues)
    }

    /// Content hash of an entry and the claims it rests on. Any edit invalidates its human review.
    public static func contentHash(of record: EntryRecord, claims: [ClaimRecord]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let entryData = (try? encoder.encode(record)) ?? Data()
        let claimData = (try? encoder.encode(claims.sorted { $0.key < $1.key })) ?? Data()
        return SHA256Digest.hex(of: String(decoding: entryData + claimData, as: UTF8.self))
    }
}

/// The human-review gate: entries may only be published when a person has reviewed exactly this text.
public struct ReviewLedger: Sendable {
    public let inputs: PipelineInputs

    public init(inputs: PipelineInputs) {
        self.inputs = inputs
    }

    public func review(for key: String) -> ReviewRecord? {
        inputs.reviews.first { $0.entryKey == key }
    }

    public func claims(for record: EntryRecord) -> [ClaimRecord] {
        ([record.purposeClaim] + (record.supportingClaims ?? [])).compactMap { inputs.claim(forKey: $0) }
    }

    public func check(entries: [EntryRecord], claims: [ClaimRecord]) -> [PipelineIssue] {
        var issues: [PipelineIssue] = []
        for record in entries {
            let hash = EntryGenerator.contentHash(of: record, claims: self.claims(for: record))
            guard let review = review(for: record.key) else {
                issues.append(.error("review", record.key, "no human review recorded; run “knowledge-pipeline review \(record.key) --reviewer <name>”"))
                continue
            }
            if review.decision != "approved" {
                issues.append(.error("review", record.key, "the review decision is “\(review.decision)”"))
            }
            if review.contentHash != hash {
                issues.append(.error("review", record.key, "the entry changed after it was reviewed; review it again"))
            }
            if !review.checklist.isComplete {
                issues.append(.error("review", record.key, "the review checklist is incomplete"))
            }
            if review.reviewer.trimmingCharacters(in: .whitespaces).isEmpty || DateParsing.parse(review.reviewedAt) == nil {
                issues.append(.error("review", record.key, "the review needs a reviewer and a valid date"))
            }
        }
        for review in inputs.reviews where !entries.contains(where: { $0.key == review.entryKey }) {
            issues.append(.warning("review", review.entryKey, "a review exists for an entry that is no longer defined"))
        }
        return issues
    }
}

/// Finds entries that disagree with each other before they reach the app.
public enum ConflictDetector {
    public static func check(inputs: PipelineInputs, entries: [String: KnowledgeEntry]) -> [PipelineIssue] {
        var issues: [PipelineIssue] = []
        let grouped = Dictionary(grouping: entries.values) { $0.pattern.lowercased() }
        for (pattern, group) in grouped where group.count > 1 {
            let disposable = group.filter { $0.contentKind.isDisposableByNature }
            let important = group.filter { !$0.contentKind.isDisposableByNature }
            if !disposable.isEmpty, !important.isEmpty {
                let undisputed = group.filter { $0.status != .disputed }
                if !undisputed.isEmpty {
                    issues.append(.error(
                        "conflicts", pattern,
                        "entries disagree about this pattern; mark every side as “disputed” so the app can show the disagreement"
                    ))
                } else {
                    issues.append(.warning("conflicts", pattern, "entries disagree; the app will display the disagreement and ask for review"))
                }
            }
        }
        for claim in inputs.claims where claim.stance == .contradicts {
            issues.append(.warning("conflicts", claim.key, "a contradicting claim is recorded; the entries that use it must be disputed"))
        }
        return issues
    }
}
