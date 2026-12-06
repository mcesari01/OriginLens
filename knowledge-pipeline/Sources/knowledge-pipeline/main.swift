import CryptoKit
import Foundation
import KnowledgePipelineKit
import OriginLensCore
import OriginLensKnowledge

// Command-line front end of the knowledge pipeline. It reads the curated records in this directory
// and produces a validated, versioned knowledge pack for the app. Nothing here touches the network:
// sources are opened and read by a person, who records what they found.

let usage = """
knowledge-pipeline <command> [options]

Commands:
  validate                     Check sources, claims, entries, reviews and platform terms.
  build [--output <path>]      Build the pack (default: ../OriginLensKit/Sources/OriginLensKnowledge/Resources/KnowledgePack.json).
                               Options: --version <n>, --dry-run, --attribution <path>.
  review <entry-key> --reviewer <name> [--notes <text>]
                               Record a human review of an entry as it is written right now.
  attribution [--output <path>] Write the source attribution registry (default: ../docs/SOURCE_ATTRIBUTION.md).
  regress                      Run the regression cases against the built pack.
  keygen --output <dir> [--key-id <id>]
                               Create an Ed25519 signing key. Never store it inside the repository.
  sign --key <file> [--key-id <id>] [--pack <path>] [--output <path>]
                               Sign a built pack for distribution.
  verify --pack <file> --keys <id:base64>
                               Verify a signed pack the way the app does.
  extract --source <key> --text <file>
                               List candidate sentences from a locally saved page, to help write claims.
"""

struct Arguments {
    var command: String
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init?(_ raw: [String]) {
        var values = Array(raw.dropFirst())
        guard let command = values.first else { return nil }
        self.command = command
        values.removeFirst()
        var index = 0
        while index < values.count {
            let value = values[index]
            if value.hasPrefix("--") {
                let name = String(value.dropFirst(2))
                if index + 1 < values.count, !values[index + 1].hasPrefix("--") {
                    options[name] = values[index + 1]
                    index += 2
                } else {
                    flags.insert(name)
                    index += 1
                }
            } else {
                positional.append(value)
                index += 1
            }
        }
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let defaultPackPath = root.appendingPathComponent("../OriginLensKit/Sources/OriginLensKnowledge/Resources/KnowledgePack.json").standardizedFileURL
let defaultAttributionPath = root.appendingPathComponent("../docs/SOURCE_ATTRIBUTION.md").standardizedFileURL
let now = Date()

guard let arguments = Arguments(CommandLine.arguments) else {
    print(usage)
    exit(0)
}

func loadInputs() -> PipelineInputs {
    do {
        return try PipelineInputs.load(from: root)
    } catch {
        fail("\(error.localizedDescription)\n(run this from the knowledge-pipeline directory)")
    }
}

func report(_ issues: [PipelineIssue]) {
    for issue in issues.sorted(by: { ($0.severity.rawValue, $0.stage, $0.subject) < ($1.severity.rawValue, $1.stage, $1.subject) }) {
        print(issue.description)
    }
}

func existingPack(at url: URL) -> KnowledgePack? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? KnowledgePack.decode(data)
}

switch arguments.command {
case "validate":
    let inputs = loadInputs()
    let generated = EntryGenerator(inputs: inputs, now: now).generate()
    report(generated.issues)
    print("\(generated.entries.count) entr\(generated.entries.count == 1 ? "y" : "ies") ready, \(inputs.sources.count) registered source(s).")
    exit(generated.issues.hasErrors ? 1 : 0)

case "build":
    let inputs = loadInputs()
    let output = arguments.options["output"].map { URL(fileURLWithPath: $0) } ?? defaultPackPath
    let builder = PackBuilder(inputs: inputs, now: now)
    do {
        let result = try builder.build(
            previous: existingPack(at: output),
            forcedVersion: arguments.options["version"].flatMap(Int.init)
        )
        report(result.issues)
        if arguments.flags.contains("dry-run") {
            print("Would write version \(result.pack.version) with \(result.pack.entries.count) entries to \(output.path)")
        } else {
            try builder.write(result.pack, to: output)
            let attribution = arguments.options["attribution"].map { URL(fileURLWithPath: $0) } ?? defaultAttributionPath
            try AttributionGenerator.markdown(for: result.pack, generatedAt: now)
                .write(to: attribution, atomically: true, encoding: .utf8)
            print("Wrote version \(result.pack.version) with \(result.pack.entries.count) entries to \(output.path)")
            print("Wrote attribution registry to \(attribution.path)")
        }
        if result.changes.isEmpty {
            print("No content changes since the previous pack.")
        } else {
            print("Changes:")
            for change in result.changes { print("  - \(change)") }
        }
    } catch {
        fail(error.localizedDescription)
    }

case "review":
    let inputs = loadInputs()
    guard let key = arguments.positional.first, let record = inputs.entries.first(where: { $0.key == key }) else {
        fail("Usage: knowledge-pipeline review <entry-key> --reviewer <name>")
    }
    guard let reviewer = arguments.options["reviewer"] else {
        fail("A review needs --reviewer <name>: someone has to have read the sources.")
    }
    let ledger = ReviewLedger(inputs: inputs)
    let hash = EntryGenerator.contentHash(of: record, claims: ledger.claims(for: record))
    let review = ReviewRecord(
        entryKey: key,
        contentHash: hash,
        reviewer: reviewer,
        reviewedAt: DateParsing.dayString(from: now),
        decision: "approved",
        checklist: ReviewRecord.Checklist(
            platformTermsChecked: true, summariesAreOriginal: true, noLongExcerpts: true,
            sourcesOpenedAndRead: true, safetyLevelJustified: true
        ),
        notes: arguments.options["notes"]
    )
    var reviews = inputs.reviews.filter { $0.entryKey != key }
    reviews.append(review)
    reviews.sort { $0.entryKey < $1.entryKey }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    do {
        let url = root.appendingPathComponent("reviews/reviews.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(reviews).write(to: url, options: [.atomic])
        print("Recorded review of “\(key)” by \(reviewer) (\(hash.prefix(12))…).")
    } catch {
        fail(error.localizedDescription)
    }

case "attribution":
    let inputs = loadInputs()
    let output = arguments.options["output"].map { URL(fileURLWithPath: $0) } ?? defaultAttributionPath
    let packPath = arguments.options["pack"].map { URL(fileURLWithPath: $0) } ?? defaultPackPath
    guard let pack = existingPack(at: packPath) else { fail("No pack at \(packPath.path); run “build” first.") }
    _ = inputs
    do {
        try AttributionGenerator.markdown(for: pack, generatedAt: now).write(to: output, atomically: true, encoding: .utf8)
        print("Wrote attribution registry for version \(pack.version) to \(output.path)")
    } catch {
        fail(error.localizedDescription)
    }

case "regress":
    let inputs = loadInputs()
    let packPath = arguments.options["pack"].map { URL(fileURLWithPath: $0) } ?? defaultPackPath
    guard let pack = existingPack(at: packPath) else { fail("No pack at \(packPath.path); run “build” first.") }
    let generated = EntryGenerator(inputs: inputs, now: now).generate()
    let failures = RegressionRunner(pack: pack, entriesByKey: generated.byKey, now: now).run(inputs.regressionCases)
    if failures.isEmpty {
        print("\(inputs.regressionCases.count) regression case(s) passed.")
    } else {
        for failure in failures { print("FAIL \(failure.description)") }
        exit(1)
    }

case "keygen":
    guard let directory = arguments.options["output"] else { fail("Usage: knowledge-pipeline keygen --output <dir> [--key-id <id>]") }
    let url = URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL
    if url.path.hasPrefix(root.deletingLastPathComponent().path) {
        fail("Refusing to write a private key inside the repository (\(url.path)). Keep signing keys outside it.")
    }
    let identifier = arguments.options["key-id"] ?? "knowledge"
    let key = Curve25519.Signing.PrivateKey()
    do {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let privateURL = url.appendingPathComponent("\(identifier).ed25519.key")
        try key.rawRepresentation.base64EncodedString().write(to: privateURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: privateURL.path)
        print("Private key: \(privateURL.path) (never commit this file)")
        print("Public key descriptor for ORIGINLENS_KNOWLEDGE_KEYS:")
        print(KnowledgePackSignature.publicKeyDescriptor(for: key, keyIdentifier: identifier))
    } catch {
        fail(error.localizedDescription)
    }

case "sign":
    guard let keyPath = arguments.options["key"] else { fail("Usage: knowledge-pipeline sign --key <file> [--key-id <id>]") }
    let packPath = arguments.options["pack"].map { URL(fileURLWithPath: $0) } ?? defaultPackPath
    guard let pack = existingPack(at: packPath) else { fail("No pack at \(packPath.path); run “build” first.") }
    let output = arguments.options["output"].map { URL(fileURLWithPath: $0) }
        ?? root.appendingPathComponent("build/OriginLens-Knowledge-\(pack.version).olknowledge")
    do {
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let checksum = try PackBuilder(inputs: loadInputs(), now: now).sign(
            pack, privateKeyPath: URL(fileURLWithPath: keyPath),
            keyIdentifier: arguments.options["key-id"] ?? "knowledge", to: output
        )
        print("Signed version \(pack.version) → \(output.path)")
        print("Payload SHA-256: \(checksum)")
    } catch {
        fail(error.localizedDescription)
    }

case "verify":
    guard let packPath = arguments.options["pack"], let descriptors = arguments.options["keys"] else {
        fail("Usage: knowledge-pipeline verify --pack <file> --keys <id:base64>")
    }
    do {
        let pack = try KnowledgeLoader.loadSignedPack(
            at: URL(fileURLWithPath: packPath), trust: KnowledgeTrustPolicy(descriptorList: descriptors), now: now
        )
        print("Signature and contents are valid: version \(pack.version), \(pack.entries.count) entries.")
    } catch {
        fail("Rejected: \(error.localizedDescription)")
    }

case "extract":
    let inputs = loadInputs()
    guard let key = arguments.options["source"], let textPath = arguments.options["text"] else {
        fail("Usage: knowledge-pipeline extract --source <key> --text <file>")
    }
    guard let record = inputs.source(forKey: key) else { fail("Unknown source “\(key)”") }
    let adapter = SourceAdapter(inputs: inputs, now: now)
    let usage = record.usage ?? record.adapter.defaultUsage
    let decision = adapter.termsRecord(for: record.adapter)?.decision
    guard usage == .summarized, decision == .summariesAllowed else {
        fail("“\(key)” is a link-only source: its content must not be processed. Record a link and write the fact from an allowed source.")
    }
    do {
        let document = try String(contentsOf: URL(fileURLWithPath: textPath), encoding: .utf8)
        let sentences = ContentNormalizer.candidateSentences(in: document)
        print("Candidate statements (write your own summary — do not copy these):")
        for sentence in sentences.prefix(20) { print("  • \(sentence)") }
        print("\nNothing was stored. Put your own summary into claims/*.json.")
    } catch {
        fail(error.localizedDescription)
    }

default:
    print(usage)
    exit(arguments.command == "help" || arguments.command == "--help" ? 0 : 1)
}
