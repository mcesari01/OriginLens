import Foundation
import OriginLensCore

/// Result of trying to load the knowledge base. Loading never throws: if anything is wrong,
/// OriginLens falls back to the pack it can trust (bundled, or none at all) and reports the problem.
public struct KnowledgeLoadReport: Sendable {
    public let base: KnowledgeBase
    /// Human-readable problems to show in Diagnostics.
    public let failures: [String]
    /// Descriptor of the installed pack, when one is present (even if it was rejected).
    public let rejectedInstalledVersion: Int?

    public init(base: KnowledgeBase, failures: [String] = [], rejectedInstalledVersion: Int? = nil) {
        self.base = base
        self.failures = failures
        self.rejectedInstalledVersion = rejectedInstalledVersion
    }
}

/// Loads knowledge packs. Everything here works offline: packs are files, never downloads.
public enum KnowledgeLoader {
    public static let bundledResourceName = "KnowledgePack"

    /// The pack that ships inside the app bundle. It is trusted because the app is code-signed.
    public static func bundledData() throws -> Data {
        guard let url = Bundle.module.url(forResource: bundledResourceName, withExtension: "json") else {
            throw KnowledgePackError.unreadable("the bundled knowledge pack is missing")
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw KnowledgePackError.unreadable(error.localizedDescription)
        }
    }

    public static func loadBundled(now: Date = Date()) -> KnowledgeLoadReport {
        do {
            let pack = try KnowledgePack.decode(try bundledData())
            let issues = KnowledgePackValidator.validate(pack, now: now)
            let base = KnowledgeBase(pack: pack, origin: .bundled, issues: issues)
            let failures = issues.errors.map(\.message)
            return KnowledgeLoadReport(base: base, failures: failures)
        } catch {
            return KnowledgeLoadReport(base: .empty, failures: [error.localizedDescription])
        }
    }

    /// Loads the active knowledge base: the installed pack when it is signed, valid and newer than
    /// the bundled one, otherwise the bundled pack.
    public static func load(
        installedURL: URL?,
        trust: KnowledgeTrustPolicy,
        applicationVersion: String? = nil,
        now: Date = Date()
    ) -> KnowledgeLoadReport {
        let bundled = loadBundled(now: now)
        guard let installedURL, FileManager.default.fileExists(atPath: installedURL.path) else { return bundled }

        do {
            let pack = try loadSignedPack(at: installedURL, trust: trust, applicationVersion: applicationVersion, now: now)
            guard pack.version > bundled.base.pack.version else {
                // After an app update the bundled pack can be newer; the older installed pack is then ignored.
                return KnowledgeLoadReport(base: bundled.base, failures: bundled.failures, rejectedInstalledVersion: pack.version)
            }
            let issues = KnowledgePackValidator.validate(pack, now: now)
            return KnowledgeLoadReport(base: KnowledgeBase(pack: pack, origin: .installed, issues: issues), failures: issues.errors.map(\.message))
        } catch {
            let message = L10n.format(
                "knowledge.load.installedRejected",
                "The installed knowledge pack was not used: %@ OriginLens is using its built-in knowledge instead.",
                error.localizedDescription
            )
            return KnowledgeLoadReport(base: bundled.base, failures: bundled.failures + [message])
        }
    }

    /// Reads, verifies and validates a signed pack file. Throws on any problem; callers keep the pack they have.
    public static func loadSignedPack(
        at url: URL,
        trust: KnowledgeTrustPolicy,
        applicationVersion: String? = nil,
        now: Date = Date()
    ) throws -> KnowledgePack {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw KnowledgePackError.unreadable(error.localizedDescription)
        }
        guard data.count <= KnowledgePackSignature.maximumPackBytes else {
            throw KnowledgePackError.tooLarge(data.count)
        }
        let envelope = try KnowledgePackEnvelope.decode(data)
        let payload = try KnowledgePackSignature.verifiedPayload(of: envelope, trust: trust)
        let pack = try KnowledgePack.decode(payload)
        guard pack.formatVersion == KnowledgePack.supportedFormatVersion else {
            throw KnowledgePackError.unsupportedFormat(pack.formatVersion)
        }
        if let required = pack.minimumApplicationVersion, let applicationVersion,
           !VersionRequirement.matches(applicationVersion, pattern: required + "+") {
            throw KnowledgePackError.requiresNewerApplication(required)
        }
        let issues = KnowledgePackValidator.validate(pack, now: now)
        if issues.hasErrors {
            throw KnowledgePackError.validationFailed(issues.errors.map(\.message))
        }
        return pack
    }
}

/// Installs user-provided, signed knowledge packs. There is no downloader: the user chooses a file,
/// and a failed installation always leaves the pack that is already in place untouched.
public struct KnowledgePackInstaller: Sendable {
    public static let installedFileName = "installed-pack.olknowledge"
    public static let fileExtension = "olknowledge"

    public let directory: URL
    public let trust: KnowledgeTrustPolicy

    public init(directory: URL, trust: KnowledgeTrustPolicy) {
        self.directory = directory
        self.trust = trust
    }

    public var installedURL: URL {
        directory.appendingPathComponent(Self.installedFileName)
    }

    public var hasInstalledPack: Bool {
        FileManager.default.fileExists(atPath: installedURL.path)
    }

    /// Verifies a pack and, only if everything checks out, replaces the installed one.
    @discardableResult
    public func install(
        from url: URL,
        activeVersion: Int,
        applicationVersion: String? = nil,
        now: Date = Date()
    ) throws -> KnowledgePackDescriptor {
        let pack = try KnowledgeLoader.loadSignedPack(at: url, trust: trust, applicationVersion: applicationVersion, now: now)
        guard pack.version > activeVersion else {
            throw KnowledgePackError.notNewer(installed: activeVersion, offered: pack.version)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw KnowledgePackError.unreadable(error.localizedDescription)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Write to a temporary file first: an interrupted install never corrupts the active pack.
            let temporary = directory.appendingPathComponent("incoming-\(UUID().uuidString).\(Self.fileExtension)")
            try data.write(to: temporary, options: [.atomic])
            if FileManager.default.fileExists(atPath: installedURL.path) {
                _ = try FileManager.default.replaceItemAt(installedURL, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: installedURL)
            }
        } catch {
            throw KnowledgePackError.unreadable(error.localizedDescription)
        }
        return KnowledgePackDescriptor(pack: pack, origin: .installed)
    }

    /// Goes back to the pack that ships with the app.
    public func removeInstalled() throws {
        guard hasInstalledPack else { return }
        try FileManager.default.removeItem(at: installedURL)
    }
}

/// Where a future, optional update mechanism would plug in.
///
/// OriginLens does not download knowledge packs: the app has no network entitlement, and the
/// default implementation reports that updates are unavailable. A later version may add a provider
/// that fetches a signed pack over https; it would still go through `KnowledgePackInstaller`, so an
/// update can never install anything that is not signed by a trusted key.
public protocol KnowledgePackUpdateSource: Sendable {
    var identifier: String { get }
    func fetchLatestPack(currentVersion: Int) async throws -> URL
}

public struct DisabledKnowledgePackUpdateSource: KnowledgePackUpdateSource {
    public let identifier = "disabled"
    public init() {}

    public func fetchLatestPack(currentVersion: Int) async throws -> URL {
        throw KnowledgePackError.unreadable(
            L10n.string("knowledge.update.disabled", "OriginLens does not download knowledge packs. Packs are installed from a file you choose.")
        )
    }
}
