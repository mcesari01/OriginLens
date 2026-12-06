import Foundation
import OriginLensCore

/// What kind of data an application left behind.
public enum LeftoverKind: String, Codable, Sendable, Hashable, CaseIterable {
    case applicationBundle
    case applicationSupport
    case caches
    case container
    case groupContainer
    case preferences
    case savedState
    case webData
    case cookies
    case logs
    case applicationScripts
    case launchAgent
    case autosave

    public var title: String {
        switch self {
        case .applicationBundle: L10n.string("leftover.bundle", "Application")
        case .applicationSupport: L10n.string("leftover.appSupport", "Application support")
        case .caches: L10n.string("leftover.caches", "Caches")
        case .container: L10n.string("leftover.container", "Sandbox container")
        case .groupContainer: L10n.string("leftover.groupContainer", "Shared container")
        case .preferences: L10n.string("leftover.preferences", "Settings")
        case .savedState: L10n.string("leftover.savedState", "Saved window state")
        case .webData: L10n.string("leftover.webData", "Web data")
        case .cookies: L10n.string("leftover.cookies", "Cookies")
        case .logs: L10n.string("leftover.logs", "Logs")
        case .applicationScripts: L10n.string("leftover.scripts", "Application scripts")
        case .launchAgent: L10n.string("leftover.launchAgent", "Background item")
        case .autosave: L10n.string("leftover.autosave", "Autosave information")
        }
    }

    /// Plain language: what this location holds, so the decision is informed rather than trusted.
    public var purpose: String {
        switch self {
        case .applicationBundle:
            L10n.string("leftover.bundle.purpose", "The app itself.")
        case .applicationSupport:
            L10n.string("leftover.appSupport.purpose", "Data the app keeps between launches: databases, downloaded content, sometimes documents.")
        case .caches:
            L10n.string("leftover.caches.purpose", "Temporary copies the app rebuilds when they are missing.")
        case .container:
            L10n.string("leftover.container.purpose", "A sandboxed app's private folder. It can hold settings and documents as well as caches.")
        case .groupContainer:
            L10n.string("leftover.groupContainer.purpose", "Data shared between an app and its extensions or helpers.")
        case .preferences:
            L10n.string("leftover.preferences.purpose", "The app's settings. Removing them resets the app to its defaults.")
        case .savedState:
            L10n.string("leftover.savedState.purpose", "Which windows were open and where. Rebuilt on the next launch.")
        case .webData:
            L10n.string("leftover.webData.purpose", "Storage used by the web engine inside the app.")
        case .cookies:
            L10n.string("leftover.cookies.purpose", "Cookies the app stored. Removing them signs you out of sites the app uses.")
        case .logs:
            L10n.string("leftover.logs.purpose", "Diagnostic output. Useful only while investigating a problem.")
        case .applicationScripts:
            L10n.string("leftover.scripts.purpose", "Scripts the app is allowed to run from its sandbox.")
        case .launchAgent:
            L10n.string("leftover.launchAgent.purpose", "An entry that starts part of the app automatically when you log in.")
        case .autosave:
            L10n.string("leftover.autosave.purpose", "Unsaved window contents the app kept for you.")
        }
    }
}

/// Why OriginLens believes an item belongs to the application. Displayed with every item: a match on the
/// bundle identifier is a fact, a match on the app's name is an inference.
public enum LeftoverMatch: String, Codable, Sendable, Hashable {
    case applicationBundle
    case bundleIdentifier
    case bundleIdentifierFile
    case groupIdentifier
    case applicationName

    public var explanation: String {
        switch self {
        case .applicationBundle:
            L10n.string("match.bundle", "This is the application bundle itself.")
        case .bundleIdentifier:
            L10n.string("match.identifier", "The folder is named exactly like the app's bundle identifier.")
        case .bundleIdentifierFile:
            L10n.string("match.identifierFile", "The file is named after the app's bundle identifier.")
        case .groupIdentifier:
            L10n.string("match.group", "The shared container carries the app's bundle identifier.")
        case .applicationName:
            L10n.string("match.name", "The folder is named exactly like the app. Another program could have created it, so check before removing.")
        }
    }

    /// A name match is weaker evidence than an identifier match and is never selected automatically.
    public var isCertain: Bool { self != .applicationName }
}

/// One item that belongs to an application, with what could be measured about it.
public struct LeftoverItem: Identifiable, Sendable, Hashable {
    public let url: URL
    public let kind: LeftoverKind
    public let match: LeftoverMatch
    public let isDirectory: Bool
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let itemCount: Int
    public let modifiedAt: Date?
    public let newestModifiedAt: Date?

    public init(
        url: URL,
        kind: LeftoverKind,
        match: LeftoverMatch,
        isDirectory: Bool,
        allocatedBytes: Int64,
        logicalBytes: Int64,
        itemCount: Int,
        modifiedAt: Date?,
        newestModifiedAt: Date?
    ) {
        self.url = url.standardizedFileURL
        self.kind = kind
        self.match = match
        self.isDirectory = isDirectory
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.itemCount = itemCount
        self.modifiedAt = modifiedAt
        self.newestModifiedAt = newestModifiedAt
    }

    public var id: String { path }
    public var path: String { PathUtilities.standardized(url.path) }
    public var name: String { url.lastPathComponent }
}

/// Finds what an application left in the user's Library.
///
/// Matching is deliberately literal: a folder is only considered part of an app when its name *is* the
/// bundle identifier, carries it (shared containers), or *is* the app's name. Substring and prefix guessing
/// would be how a cleaner deletes someone else's data, so it is not done here.
public struct LeftoverLocator: Sendable {
    struct Root: Sendable {
        let relativePath: String
        let kind: LeftoverKind
        /// Suffixes that make `<bundle identifier><suffix>` a match in this folder.
        let fileSuffixes: [String]
        /// Whether a folder named exactly like the application counts here.
        let allowsNameMatch: Bool
        /// Whether `<bundle identifier>.<something>.plist` counts (the ByHost naming scheme).
        let allowsByHostNames: Bool
        /// Whether a name carrying the identifier counts (shared containers are prefixed with a team ID).
        let allowsGroupNames: Bool

        init(
            _ relativePath: String,
            _ kind: LeftoverKind,
            fileSuffixes: [String] = [],
            allowsNameMatch: Bool = false,
            allowsByHostNames: Bool = false,
            allowsGroupNames: Bool = false
        ) {
            self.relativePath = relativePath
            self.kind = kind
            self.fileSuffixes = fileSuffixes
            self.allowsNameMatch = allowsNameMatch
            self.allowsByHostNames = allowsByHostNames
            self.allowsGroupNames = allowsGroupNames
        }
    }

    /// The only places OriginLens looks. Documents, Desktop and anything else the user owns are not on the
    /// list: an uninstaller has no business there.
    static let roots: [Root] = [
        Root("Library/Application Support", .applicationSupport, allowsNameMatch: true),
        Root("Library/Caches", .caches, allowsNameMatch: true),
        Root("Library/Containers", .container),
        Root("Library/Group Containers", .groupContainer, allowsGroupNames: true),
        Root("Library/Preferences", .preferences, fileSuffixes: [".plist"]),
        Root("Library/Preferences/ByHost", .preferences, allowsByHostNames: true),
        Root("Library/Saved Application State", .savedState, fileSuffixes: [".savedState"]),
        Root("Library/HTTPStorages", .webData, fileSuffixes: [".binarycookies"]),
        Root("Library/WebKit", .webData),
        Root("Library/Cookies", .cookies, fileSuffixes: [".binarycookies"]),
        Root("Library/Logs", .logs, allowsNameMatch: true),
        Root("Library/Application Scripts", .applicationScripts),
        Root("Library/LaunchAgents", .launchAgent, fileSuffixes: [".plist"]),
        Root("Library/Autosave Information", .autosave, allowsNameMatch: true),
    ]

    public let homeDirectory: URL
    /// Stops measuring a folder after this many items, so one pathological folder cannot hold the app up.
    public let measurementLimit: Int

    public init(homeDirectory: URL, measurementLimit: Int = 200_000) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.measurementLimit = measurementLimit
    }

    public func leftovers(for application: InstalledApplication) -> [LeftoverItem] {
        let identifier = application.bundleIdentifier.lowercased()
        let name = application.name.lowercased()
        var items: [LeftoverItem] = []
        var seen = Set<String>()

        for root in Self.roots {
            let folder = homeDirectory.appending(path: root.relativePath, directoryHint: .isDirectory)
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: []
            ) else { continue }

            for entry in entries {
                guard let match = Self.match(name: entry.lastPathComponent, identifier: identifier, applicationName: name, root: root) else { continue }
                let path = PathUtilities.standardized(entry.path)
                guard seen.insert(path).inserted else { continue }
                guard let item = measure(entry, kind: root.kind, match: match) else { continue }
                items.append(item)
            }
        }
        return items.sorted { $0.allocatedBytes > $1.allocatedBytes }
    }

    static func match(name rawName: String, identifier: String, applicationName: String, root: Root) -> LeftoverMatch? {
        let name = rawName.lowercased()
        if name == identifier { return .bundleIdentifier }
        for suffix in root.fileSuffixes where name == (identifier + suffix).lowercased() {
            return .bundleIdentifierFile
        }
        if root.allowsByHostNames, name.hasPrefix(identifier + "."), name.hasSuffix(".plist") {
            return .bundleIdentifierFile
        }
        if root.allowsGroupNames, name.hasSuffix("." + identifier) {
            return .groupIdentifier
        }
        if root.allowsNameMatch, !applicationName.isEmpty, name == applicationName {
            return .applicationName
        }
        return nil
    }

    /// Measures one item without following symbolic links. A link is reported as itself, never as what it
    /// points at, so a link into a document folder can never be counted — or moved — as app data.
    func measure(_ url: URL, kind: LeftoverKind, match: LeftoverMatch) -> LeftoverItem? {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
            .fileSizeKey, .totalFileSizeKey, .contentModificationDateKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let isSymbolicLink = values.isSymbolicLink ?? false
        let isDirectory = (values.isDirectory ?? false) && !isSymbolicLink
        let modified = values.contentModificationDate

        if !isDirectory {
            return LeftoverItem(
                url: url,
                kind: kind,
                match: match,
                isDirectory: false,
                allocatedBytes: Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0),
                logicalBytes: Int64(values.totalFileSize ?? values.fileSize ?? 0),
                itemCount: 1,
                modifiedAt: modified,
                newestModifiedAt: modified
            )
        }

        var allocated: Int64 = 0
        var logical: Int64 = 0
        var count = 0
        var newest = modified
        let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        )
        while let child = enumerator?.nextObject() as? URL {
            count += 1
            if count > measurementLimit {
                enumerator?.skipDescendants()
                break
            }
            guard let childValues = try? child.resourceValues(forKeys: keys) else { continue }
            if childValues.isSymbolicLink == true { continue }
            allocated += Int64(childValues.totalFileAllocatedSize ?? childValues.fileAllocatedSize ?? 0)
            logical += Int64(childValues.totalFileSize ?? childValues.fileSize ?? 0)
            if let date = childValues.contentModificationDate, date > (newest ?? .distantPast) {
                newest = date
            }
        }
        return LeftoverItem(
            url: url,
            kind: kind,
            match: match,
            isDirectory: true,
            allocatedBytes: allocated,
            logicalBytes: logical,
            itemCount: count,
            modifiedAt: modified,
            newestModifiedAt: newest
        )
    }
}
