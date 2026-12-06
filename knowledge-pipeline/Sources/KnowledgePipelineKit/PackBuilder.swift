import CryptoKit
import Foundation
import OriginLensClassification
import OriginLensCore
import OriginLensKnowledge

/// Assembles, versions, signs and documents a knowledge pack.
public struct PackBuilder: Sendable {
    public struct Result: Sendable {
        public let pack: KnowledgePack
        public let issues: [PipelineIssue]
        public let changes: [String]
    }

    public let inputs: PipelineInputs
    public let identifier: String
    public let title: String
    public let publisher: String
    public let policyURL: URL?
    public let now: Date

    public init(
        inputs: PipelineInputs,
        identifier: String = "com.csrworks.originlens.knowledge.core",
        title: String = "OriginLens core knowledge",
        publisher: String = "OriginLens",
        policyURL: URL? = URL(string: "https://github.com/mcesari01/OriginLens/blob/main/docs/COMMUNITY_SOURCE_POLICY.md"),
        now: Date = Date()
    ) {
        self.inputs = inputs
        self.identifier = identifier
        self.title = title
        self.publisher = publisher
        self.policyURL = policyURL
        self.now = now
    }

    /// Builds the pack. `previous` is the pack currently published, used to decide the new version
    /// and to describe what changed.
    public func build(previous: KnowledgePack?, forcedVersion: Int? = nil) throws -> Result {
        let generated = EntryGenerator(inputs: inputs, now: now).generate()
        var issues = generated.issues
        if issues.hasErrors {
            throw PipelineError.validationFailed(issues.errors)
        }

        let entries = generated.entries.sorted { $0.pattern.lowercased() < $1.pattern.lowercased() }
        let changes = Self.changes(from: previous?.entries ?? [], to: entries)
        let version: Int
        if let forcedVersion {
            version = forcedVersion
        } else if let previous {
            version = changes.isEmpty ? previous.version : previous.version + 1
        } else {
            version = 1
        }

        let pack = KnowledgePack(
            identifier: identifier,
            version: version,
            title: title,
            summary: "Structured facts about where files come from, with the sources they rest on.",
            createdAt: now,
            publisher: publisher,
            policyURL: policyURL,
            minimumApplicationVersion: nil,
            entries: entries
        )

        for issue in KnowledgePackValidator.validate(pack, now: now) {
            issues.append(PipelineIssue(
                issue.severity == .error ? .error : .warning, stage: "pack", subject: issue.code.rawValue, message: issue.message
            ))
        }
        if issues.hasErrors {
            throw PipelineError.validationFailed(issues.errors)
        }
        return Result(pack: pack, issues: issues, changes: changes)
    }

    static func changes(from old: [KnowledgeEntry], to new: [KnowledgeEntry]) -> [String] {
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newByID = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changes: [String] = []
        for (id, entry) in newByID where oldByID[id] == nil {
            changes.append("added “\(entry.title)” (\(entry.pattern))")
        }
        for (id, entry) in oldByID where newByID[id] == nil {
            changes.append("removed “\(entry.title)” (\(entry.pattern))")
        }
        for (id, entry) in newByID {
            guard let previous = oldByID[id], previous != entry else { continue }
            changes.append("updated “\(entry.title)” (\(entry.pattern))")
        }
        return changes.sorted()
    }

    /// Writes the pack where the app expects the bundled resource.
    public func write(_ pack: KnowledgePack, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pack.encoded().write(to: url, options: [.atomic])
    }

    /// Produces a signed pack file for distribution.
    public func sign(_ pack: KnowledgePack, privateKeyPath: URL, keyIdentifier: String, to url: URL) throws -> String {
        let text = try String(contentsOf: privateKeyPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: text), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
            throw PipelineError.invalidInput("\(privateKeyPath.path) does not contain a base64 Ed25519 private key")
        }
        let envelope = try KnowledgePackSignature.sign(payload: try pack.encoded(), with: key, keyIdentifier: keyIdentifier)
        try envelope.encoded().write(to: url, options: [.atomic])
        return envelope.payloadChecksum
    }
}

/// Generates the attribution registry that ships with the repository and is shown in the app.
public enum AttributionGenerator {
    public static func markdown(for pack: KnowledgePack, generatedAt: Date) -> String {
        var lines: [String] = []
        lines.append("# Knowledge Source Attribution")
        lines.append("")
        lines.append("Generated by `knowledge-pipeline attribution` on \(DateParsing.dayString(from: generatedAt)) from")
        lines.append("`\(pack.identifier)` version \(pack.version) (\(pack.entries.count) entries, \(pack.sources.count) sources).")
        lines.append("")
        lines.append("OriginLens stores links, publishers and attribution metadata. Summaries in the knowledge base are")
        lines.append("written by the curators in their own words; no source text is copied into the app. Listing a source")
        lines.append("does not imply that its publisher endorses OriginLens.")
        lines.append("")

        let byTier = Dictionary(grouping: pack.sources) { $0.tier }
        for tier in EvidenceTier.allCases.sorted(by: { $0.priority < $1.priority }) {
            guard let sources = byTier[tier], !sources.isEmpty else { continue }
            lines.append("## \(tier.title)")
            lines.append("")
            lines.append("| Publisher | Source | Retrieved | Licence | Use |")
            lines.append("| --- | --- | --- | --- | --- |")
            for source in sources.sorted(by: { ($0.publisher, $0.title) < ($1.publisher, $1.title) }) {
                let licence = source.licenseText ?? "—"
                let usage = source.usage == .linkOnly ? "Link only (content not reused)" : "Summarized in our own words"
                lines.append("| \(source.publisher) | [\(source.title)](\(source.url.absoluteString)) | \(DateParsing.dayString(from: source.retrievedAt)) | \(licence) | \(usage) |")
            }
            lines.append("")
        }

        lines.append("## Entries")
        lines.append("")
        lines.append("| Pattern | Entry | Kind | Evidence | Sources | Last verified |")
        lines.append("| --- | --- | --- | --- | --- | --- |")
        for entry in pack.entries.sorted(by: { $0.pattern.lowercased() < $1.pattern.lowercased() }) {
            let publishers = entry.sources.map(\.publisher).uniquedPreservingOrder().joined(separator: ", ")
            lines.append("| `\(entry.pattern)` | \(entry.title) | \(entry.contentKind.rawValue) | \(entry.evidenceTier.rawValue) | \(publishers) | \(DateParsing.dayString(from: entry.lastVerifiedAt)) |")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

extension Sequence where Element: Hashable {
    func uniquedPreservingOrder() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

/// Runs the regression cases against a built pack, using the app's own provider.
public struct RegressionRunner: Sendable {
    public struct Failure: Sendable, Hashable, CustomStringConvertible {
        public let path: String
        public let reason: String
        public var description: String { "\(path): \(reason)" }
    }

    public let pack: KnowledgePack
    public let entriesByKey: [String: KnowledgeEntry]
    public let home: String
    public let now: Date

    public init(pack: KnowledgePack, entriesByKey: [String: KnowledgeEntry], home: String = "/Users/example", now: Date = Date()) {
        self.pack = pack
        self.entriesByKey = entriesByKey
        self.home = home
        self.now = now
    }

    public func run(_ cases: [RegressionCase]) -> [Failure] {
        let engine = ClassificationEngine(homeDirectory: URL(fileURLWithPath: home))
        let base = KnowledgeBase(pack: pack, origin: .bundled, issues: KnowledgePackValidator.validate(pack, now: now))
        let provider = KnowledgeBaseClassificationProvider(base: base, systemVersion: "15.4.0", homeDirectory: home)
        var failures: [Failure] = []

        for testCase in cases {
            let path = testCase.path.replacingOccurrences(of: "~", with: home)
            let context = ClassificationContext(
                location: engine.location(for: path),
                kind: .directory,
                flags: [.directory],
                logicalSize: 100 * 1_048_576,
                allocatedSize: 100 * 1_048_576,
                modified: now.addingTimeInterval(-120 * 86_400),
                newestModified: now.addingTimeInterval(-120 * 86_400)
            )
            let baseline = engine.explain(context, inventory: nil, now: now)
            let refined = SafetyGuard.constrainRefinement(
                baseline: baseline,
                refined: provider.refine(baseline, context: context, inventory: nil, now: now),
                allowCategoryChange: baseline.category == .unknown
            )

            if let expectedKey = testCase.expectedEntryKey {
                let expectedID = entriesByKey[expectedKey]?.id
                if expectedID == nil {
                    failures.append(Failure(path: testCase.path, reason: "unknown expected entry “\(expectedKey)”"))
                } else if refined.knowledgeEntryID != expectedID {
                    let matched = refined.knowledge?.primaryMatch?.entry.title ?? "none"
                    failures.append(Failure(path: testCase.path, reason: "expected entry “\(expectedKey)”, matched “\(matched)”"))
                }
            } else if refined.knowledge != nil {
                failures.append(Failure(path: testCase.path, reason: "expected no knowledge match, found “\(refined.knowledge?.primaryMatch?.entry.title ?? "")”"))
            }
            if let ceiling = testCase.mustNotBeMorePermissiveThan?.value, refined.safetyLevel < ceiling {
                failures.append(Failure(path: testCase.path, reason: "safety \(String(describing: refined.safetyLevel)) is more permissive than \(String(describing: ceiling))"))
            }
            if let tier = testCase.expectedTier, refined.evidenceTier != tier {
                failures.append(Failure(path: testCase.path, reason: "expected tier \(tier.rawValue), found \(refined.evidenceTier.rawValue)"))
            }
            if let kind = testCase.expectedContentKind, refined.knowledge?.primaryMatch?.entry.contentKind != kind {
                failures.append(Failure(path: testCase.path, reason: "expected content kind \(kind.rawValue)"))
            }
        }
        return failures
    }
}
