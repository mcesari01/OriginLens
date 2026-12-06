import Darwin
import Foundation
import OriginLensClassification
import OriginLensCore
import Security
import UniformTypeIdentifiers

/// Collects volume information and targeted (stage 2) metadata for individual items.
///
/// Only attributes and small metadata records are read: extended attributes, `Info.plist` of application
/// bundles and code-signing information. Document contents are never read.
public struct MetadataCollector: Sendable {
    /// Reported for every location instead of the real volume. Demos use it; the app itself never sets it.
    public var volumeOverride: VolumeInfo?

    public init(volumeOverride: VolumeInfo? = nil) {
        self.volumeOverride = volumeOverride
    }

    public func volumeInfo(for url: URL) -> VolumeInfo? {
        if let volumeOverride { return volumeOverride }
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeURLKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeIsInternalKey, .volumeLocalizedFormatDescriptionKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        return VolumeInfo(
            name: values.volumeName ?? url.lastPathComponent,
            mountPath: values.volume?.path ?? "/",
            totalCapacity: values.volumeTotalCapacity.map(Int64.init),
            availableCapacity: values.volumeAvailableCapacity.map(Int64.init),
            availableForImportantUsage: values.volumeAvailableCapacityForImportantUsage,
            isInternal: values.volumeIsInternal,
            supportsTrash: nil,
            fileSystemName: values.volumeLocalizedFormatDescription
        )
    }

    public func deepMetadata(for url: URL, includeCodeSignature: Bool = true) -> DeepMetadata {
        let path = url.path
        var metadata = DeepMetadata()
        var info = stat()
        guard lstat(path, &info) == 0 else {
            metadata.errors.append(String(cString: strerror(errno)))
            return metadata
        }
        metadata.linkCount = Int(info.st_nlink)
        metadata.fileIdentifier = UInt64(info.st_ino)
        metadata.permissions = Self.permissionString(mode: info.st_mode)
        metadata.ownerName = getpwuid(info.st_uid).flatMap { $0.pointee.pw_name.map { String(cString: $0) } } ?? "\(info.st_uid)"
        metadata.groupName = getgrgid(info.st_gid).flatMap { $0.pointee.gr_name.map { String(cString: $0) } } ?? "\(info.st_gid)"
        metadata.isDataless = info.st_flags & UInt32(SF_DATALESS) != 0
        metadata.isSymbolicLink = info.st_mode & S_IFMT == S_IFLNK
        if metadata.isSymbolicLink {
            metadata.symbolicLinkDestination = try? FileManager.default.destinationOfSymbolicLink(atPath: path)
        }

        let keys: Set<URLResourceKey> = [.typeIdentifierKey, .localizedTypeDescriptionKey, .isHiddenKey, .isPackageKey, .volumeNameKey, .volumeUUIDStringKey]
        if let values = try? url.resourceValues(forKeys: keys) {
            metadata.typeIdentifier = values.typeIdentifier
            metadata.typeDescription = values.localizedTypeDescription
            metadata.isHidden = values.isHidden ?? false
            metadata.isPackage = values.isPackage ?? false
            metadata.volumeName = values.volumeName
            metadata.volumeIdentifier = values.volumeUUIDString
        }

        if metadata.isPackage && !metadata.isSymbolicLink, let bundle = Bundle(url: url) {
            metadata.bundleIdentifier = bundle.bundleIdentifier
            metadata.bundleName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            metadata.bundleVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            if includeCodeSignature, url.pathExtension.lowercased() == "app" {
                metadata.codeSignature = Self.signingSummary(for: url)
            }
        }

        metadata.extendedAttributeNames = Self.extendedAttributeNames(atPath: path)
        if metadata.extendedAttributeNames.contains("com.apple.quarantine"),
           let data = Self.extendedAttribute("com.apple.quarantine", atPath: path),
           let value = String(data: data, encoding: .utf8) {
            // Format: flags;hex-timestamp;agent;identifier
            let fields = value.split(separator: ";", omittingEmptySubsequences: false)
            if fields.count > 2 {
                let agent = String(fields[2])
                metadata.quarantineAgent = agent.isEmpty ? nil : agent
                if let seconds = UInt64(fields[1], radix: 16) {
                    metadata.quarantineDate = Date(timeIntervalSince1970: TimeInterval(seconds))
                }
            }
        }
        if metadata.extendedAttributeNames.contains("com.apple.metadata:kMDItemWhereFroms"),
           let data = Self.extendedAttribute("com.apple.metadata:kMDItemWhereFroms", atPath: path),
           let sources = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] {
            metadata.downloadSources = sources
        }
        return metadata
    }

    static func permissionString(mode: mode_t) -> String {
        let symbols: [(mode_t, Character)] = [
            (S_IRUSR, "r"), (S_IWUSR, "w"), (S_IXUSR, "x"), (S_IRGRP, "r"), (S_IWGRP, "w"), (S_IXGRP, "x"),
            (S_IROTH, "r"), (S_IWOTH, "w"), (S_IXOTH, "x"),
        ]
        return String(symbols.map { mode & $0.0 != 0 ? $0.1 : "-" })
    }

    static func extendedAttributeNames(atPath path: String) -> [String] {
        let length = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: length)
        let read = listxattr(path, &buffer, length, XATTR_NOFOLLOW)
        guard read > 0 else { return [] }
        return buffer.prefix(read).split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
    }

    static func extendedAttribute(_ name: String, atPath path: String, maximumLength: Int = 64 * 1024) -> Data? {
        let length = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0, length <= maximumLength else { return nil }
        var data = Data(count: length)
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, length, 0, XATTR_NOFOLLOW) }
        return read > 0 ? data.prefix(read) : nil
    }

    /// Describes who signed an application without validating every resource (which would read the whole bundle).
    static func signingSummary(for url: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
              let dictionary = information as? [String: Any] else {
            return L10n.string("signature.unknown", "Signature could not be read")
        }
        if let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certificates.first,
           let summary = SecCertificateCopySubjectSummary(leaf) as String? {
            return summary
        }
        if dictionary[kSecCodeInfoIdentifier as String] != nil {
            return L10n.string("signature.adhoc", "Ad-hoc signed (no developer identity)")
        }
        return L10n.string("signature.none", "Not signed")
    }
}

/// Stage 2 lookup of installed applications, based on the standard application folders.
public final class InstalledApplicationsInventory: ApplicationInventory, @unchecked Sendable {
    private struct Snapshot {
        var names: Set<String>
        var namesByBundleIdentifier: [String: String]
        var versionsByBundleIdentifier: [String: String]
    }

    private let folders: [URL]
    private let runningBundleIdentifiers: @Sendable () -> Set<String>
    private let lock = NSLock()
    private var snapshot: Snapshot?

    public init(folders: [URL]? = nil, runningBundleIdentifiers: @escaping @Sendable () -> Set<String> = { [] }) {
        self.folders = folders ?? [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            SystemPaths.realHomeDirectory.appendingPathComponent("Applications"),
        ]
        self.runningBundleIdentifiers = runningBundleIdentifiers
    }

    private func load() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        if let snapshot { return snapshot }
        var names = Set<String>()
        var byIdentifier: [String: String] = [:]
        var versions: [String: String] = [:]
        for folder in folders {
            guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            for item in items where item.pathExtension.lowercased() == "app" {
                let name = item.deletingPathExtension().lastPathComponent
                names.insert(name)
                if let bundle = Bundle(url: item), let identifier = bundle.bundleIdentifier {
                    byIdentifier[identifier.lowercased()] = name
                    if let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String {
                        versions[identifier.lowercased()] = version
                    }
                }
            }
        }
        let loaded = Snapshot(names: names, namesByBundleIdentifier: byIdentifier, versionsByBundleIdentifier: versions)
        snapshot = loaded
        return loaded
    }

    public func isInstalled(bundleIdentifier: String) -> Bool {
        load().namesByBundleIdentifier[bundleIdentifier.lowercased()] != nil
    }

    public func isRunning(bundleIdentifier: String) -> Bool {
        let lower = bundleIdentifier.lowercased()
        return runningBundleIdentifiers().contains { $0.lowercased() == lower }
    }

    public func applicationName(bundleIdentifier: String) -> String? {
        load().namesByBundleIdentifier[bundleIdentifier.lowercased()]
    }

    public func installedApplicationNames() -> Set<String> {
        load().names
    }

    public func applicationVersion(bundleIdentifier: String) -> String? {
        load().versionsByBundleIdentifier[bundleIdentifier.lowercased()]
    }
}
