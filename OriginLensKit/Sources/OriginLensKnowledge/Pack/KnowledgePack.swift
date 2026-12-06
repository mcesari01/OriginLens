import Foundation
import OriginLensCore

/// A versioned, curated set of knowledge entries.
///
/// One pack ships inside the app; users can additionally install a signed pack (see
/// `KnowledgePackInstaller`). Packs contain structured facts, short original summaries and links —
/// never copies of the pages they were written from.
public struct KnowledgePack: Codable, Sendable, Hashable {
    /// The only pack format this version of OriginLens understands.
    public static let supportedFormatVersion = 1

    public let formatVersion: Int
    /// Reverse-DNS identifier of the pack, e.g. `com.example.originlens.knowledge.core`.
    public let identifier: String
    /// Monotonic version. A pack may only be replaced by a pack with a higher version.
    public let version: Int
    public let title: String
    public let summary: String?
    public let createdAt: Date
    /// Who assembled the pack, shown in the attribution sheet.
    public let publisher: String?
    /// Link to the policy that governs which sources may be used.
    public let policyURL: URL?
    /// Minimum OriginLens marketing version required, e.g. "0.2.0".
    public let minimumApplicationVersion: String?
    public let entries: [KnowledgeEntry]

    public init(
        formatVersion: Int = KnowledgePack.supportedFormatVersion,
        identifier: String,
        version: Int,
        title: String,
        summary: String? = nil,
        createdAt: Date,
        publisher: String? = nil,
        policyURL: URL? = nil,
        minimumApplicationVersion: String? = nil,
        entries: [KnowledgeEntry]
    ) {
        self.formatVersion = formatVersion
        self.identifier = identifier
        self.version = version
        self.title = title
        self.summary = summary
        self.createdAt = createdAt
        self.publisher = publisher
        self.policyURL = policyURL
        self.minimumApplicationVersion = minimumApplicationVersion
        self.entries = entries
    }

    public static let empty = KnowledgePack(
        identifier: "com.example.originlens.knowledge.empty",
        version: 0,
        title: L10n.string("knowledge.pack.none", "No knowledge pack"),
        createdAt: Date(timeIntervalSince1970: 0),
        entries: []
    )

    /// Every source in the pack, listed once, strongest evidence first.
    public var sources: [SourceReference] {
        var seen = Set<UUID>()
        var result: [SourceReference] = []
        for entry in entries {
            for source in entry.sources where seen.insert(source.id).inserted {
                result.append(source)
            }
        }
        return result.sorted { ($0.tier.priority, $0.publisher.lowercased(), $0.title) < ($1.tier.priority, $1.publisher.lowercased(), $1.title) }
    }

    public var applicableEntries: [KnowledgeEntry] {
        entries.filter(\.status.isApplicable)
    }

    // MARK: Coding

    /// Decoder used for every pack: dates may be written as `2026-09-15` or as a full ISO 8601 stamp.
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = DateParsing.parse(text) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognized date “\(text)”")
        }
        return decoder
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(DateParsing.iso8601String(from: date))
        }
        return encoder
    }

    public static func decode(_ data: Data) throws -> KnowledgePack {
        do {
            return try makeDecoder().decode(KnowledgePack.self, from: data)
        } catch {
            throw KnowledgePackError.malformed(error.localizedDescription)
        }
    }

    public func encoded() throws -> Data {
        try KnowledgePack.makeEncoder().encode(self)
    }
}

/// Date parsing shared by packs and the pipeline.
public enum DateParsing {
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    public static func parse(_ text: String) -> Date? {
        if text.count == 10, let day = dayFormatter.date(from: text) { return day }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    public static func iso8601String(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    public static func dayString(from date: Date) -> String {
        dayFormatter.string(from: date)
    }
}

/// Everything that can go wrong while loading or installing a pack. Failures are always safe:
/// the pack that is already active keeps working.
public enum KnowledgePackError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case malformed(String)
    case unsupportedFormat(Int)
    case tooLarge(Int)
    case notSigned
    case noTrustedKeys
    case untrustedKey(String)
    case invalidSignature
    case validationFailed([String])
    case notNewer(installed: Int, offered: Int)
    case requiresNewerApplication(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let reason):
            L10n.format("knowledge.error.unreadable", "The knowledge pack could not be read: %@", reason)
        case .malformed(let reason):
            L10n.format("knowledge.error.malformed", "The knowledge pack is not in a format OriginLens understands: %@", reason)
        case .unsupportedFormat(let version):
            L10n.format("knowledge.error.format", "This knowledge pack uses format %ld, which needs a newer version of OriginLens.", version)
        case .tooLarge(let bytes):
            L10n.format("knowledge.error.tooLarge", "The knowledge pack is too large (%ld bytes).", bytes)
        case .notSigned:
            L10n.string("knowledge.error.notSigned", "The knowledge pack is not signed. OriginLens only installs signed packs.")
        case .noTrustedKeys:
            L10n.string("knowledge.error.noKeys", "This build has no trusted knowledge-pack key, so packs cannot be installed.")
        case .untrustedKey(let identifier):
            L10n.format("knowledge.error.untrustedKey", "The knowledge pack was signed with an unknown key (%@).", identifier)
        case .invalidSignature:
            L10n.string("knowledge.error.signature", "The signature of the knowledge pack does not match its contents. It was not installed.")
        case .validationFailed(let problems):
            L10n.format("knowledge.error.validation", "The knowledge pack did not pass validation: %@", problems.prefix(3).joined(separator: "; "))
        case .notNewer(let installed, let offered):
            L10n.format("knowledge.error.notNewer", "This pack (version %ld) is not newer than the installed one (version %ld).", offered, installed)
        case .requiresNewerApplication(let version):
            L10n.format("knowledge.error.appVersion", "This knowledge pack needs OriginLens %@ or newer.", version)
        }
    }
}

/// Where the active pack came from.
public enum KnowledgePackOrigin: String, Codable, Sendable, Hashable {
    /// Shipped inside the (code-signed) application bundle.
    case bundled
    /// Installed by the user from a signed pack file.
    case installed
    /// Nothing loaded — OriginLens works from its built-in rules alone.
    case none

    public var title: String {
        switch self {
        case .bundled: L10n.string("knowledge.origin.bundled", "Built into this version of OriginLens")
        case .installed: L10n.string("knowledge.origin.installed", "Installed knowledge pack")
        case .none: L10n.string("knowledge.origin.none", "No knowledge pack")
        }
    }
}

/// Short description of a pack, for Settings and Diagnostics.
public struct KnowledgePackDescriptor: Sendable, Hashable, Codable {
    public let identifier: String
    public let version: Int
    public let title: String
    public let publisher: String?
    public let createdAt: Date
    public let entryCount: Int
    public let sourceCount: Int
    public let communityEntryCount: Int
    public let origin: KnowledgePackOrigin
    public let oldestVerification: Date?

    public init(pack: KnowledgePack, origin: KnowledgePackOrigin) {
        identifier = pack.identifier
        version = pack.version
        title = pack.title
        publisher = pack.publisher
        createdAt = pack.createdAt
        entryCount = pack.entries.count
        sourceCount = pack.sources.count
        communityEntryCount = pack.entries.filter(\.isCommunityOnly).count
        self.origin = origin
        oldestVerification = pack.entries.map(\.lastVerifiedAt).min()
    }
}
