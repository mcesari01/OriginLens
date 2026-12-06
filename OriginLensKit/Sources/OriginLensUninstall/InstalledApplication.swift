import Foundation
import OriginLensCore

/// An application found in one of the standard application folders.
public struct InstalledApplication: Identifiable, Sendable, Hashable {
    public let bundleIdentifier: String
    public let name: String
    public let version: String?
    public let url: URL

    public init(bundleIdentifier: String, name: String, version: String? = nil, url: URL) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.version = version
        self.url = url.standardizedFileURL
    }

    public var id: String { PathUtilities.standardized(url.path) }
    public var path: String { PathUtilities.standardized(url.path) }

    /// Applications that ship with macOS. OriginLens never offers to remove them: they are managed by the
    /// system, and removing one can break software updates.
    public var isSystemApplication: Bool {
        if bundleIdentifier.lowercased().hasPrefix("com.apple.") { return true }
        return path.hasPrefix("/System/")
    }
}

/// Lists the applications OriginLens may reason about.
public protocol ApplicationCatalog: Sendable {
    func applications() -> [InstalledApplication]
}

/// Reads `.app` bundles from the standard application folders. Reading is enough here — nothing is opened,
/// launched or modified, and only `Info.plist` is parsed.
public struct FolderApplicationCatalog: ApplicationCatalog {
    public static let standardFolders: [URL] = [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
        SystemPaths.realHomeDirectory.appendingPathComponent("Applications", isDirectory: true),
    ]

    public let folders: [URL]
    /// Applications can sit one folder deep (`/Applications/Adobe/…`), so one extra level is listed.
    public let nestedDepth: Int

    public init(folders: [URL] = FolderApplicationCatalog.standardFolders, nestedDepth: Int = 1) {
        self.folders = folders
        self.nestedDepth = nestedDepth
    }

    public func applications() -> [InstalledApplication] {
        var found: [String: InstalledApplication] = [:]
        for folder in folders {
            collect(in: folder, depth: nestedDepth, into: &found)
        }
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func collect(in folder: URL, depth: Int, into found: inout [String: InstalledApplication]) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return }
        for entry in entries {
            if entry.pathExtension.lowercased() == "app" {
                if let application = Self.application(at: entry) {
                    found[application.id] = application
                }
                continue
            }
            guard depth > 0, (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            collect(in: entry, depth: depth - 1, into: &found)
        }
    }

    /// Reads one bundle. Returns `nil` when it declares no bundle identifier: without one there is nothing
    /// reliable to match leftovers against, and OriginLens does not guess.
    public static func application(at url: URL) -> InstalledApplication? {
        guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier, !identifier.isEmpty else { return nil }
        let info = bundle.infoDictionary
        let name = (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApplication(
            bundleIdentifier: identifier,
            name: name,
            version: info?["CFBundleShortVersionString"] as? String,
            url: url
        )
    }
}

/// A fixed list, for tests and previews.
public struct FixedApplicationCatalog: ApplicationCatalog {
    public let list: [InstalledApplication]

    public init(_ list: [InstalledApplication]) {
        self.list = list
    }

    public func applications() -> [InstalledApplication] { list }
}
