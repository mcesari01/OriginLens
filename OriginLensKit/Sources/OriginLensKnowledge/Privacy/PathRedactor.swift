import Foundation
import OriginLensCore

/// Turns a real path into a generic pattern that carries no personal information.
///
/// Used for two things: the search text of "Search community sources", and the key under which
/// local feedback is stored. Both must never contain the user's name, project names or unique file
/// names — see `docs/EXTERNAL_SEARCH_PRIVACY.md`.
public struct PathRedactor: Sendable {
    /// What was taken out of the path, so it can be explained before anything is sent.
    public struct Redaction: Sendable, Hashable, Identifiable {
        public enum Kind: String, Sendable, Hashable {
            case userName
            case projectOrFolderName
            case fileName
            case uniqueIdentifier
            case versionName

            public var summary: String {
                switch self {
                case .userName: L10n.string("redaction.userName", "your user name")
                case .projectOrFolderName: L10n.string("redaction.folderName", "a folder name that is yours, not the app's")
                case .fileName: L10n.string("redaction.fileName", "the file name (only the kind of file is kept)")
                case .uniqueIdentifier: L10n.string("redaction.identifier", "an identifier that is unique to this Mac")
                case .versionName: L10n.string("redaction.version", "a version-specific folder name")
                }
            }
        }

        public let kind: Kind
        /// How many components of this kind were removed.
        public let count: Int

        public init(kind: Kind, count: Int = 1) {
            self.kind = kind
            self.count = count
        }

        public var id: String { kind.rawValue }

        public var summary: String {
            count <= 1
                ? L10n.format("redaction.one", "Removed %@.", kind.summary)
                : L10n.format("redaction.many", "Removed %ld items: %@.", count, kind.summary)
        }
    }

    public struct Result: Sendable, Hashable {
        /// Generic form of the path, e.g. `~/Library/Application Support/<app>/Cache`.
        public let genericPattern: String
        /// Words that may be used in a search, in the order they should appear.
        public let terms: [String]
        public let redactions: [Redaction]
    }

    /// Folder names that are part of macOS or of a well-known tool and say nothing about the user.
    static let structuralNames: Set<String> = [
        "library", "application support", "caches", "cache", "cachedata", "code cache", "gpucache", "containers",
        "group containers", "preferences", "logs", "saved application state", "webkit", "httpstorages", "cookies",
        "developer", "xcode", "deriveddata", "coresimulator", "devices", "archives", "ios devicesupport",
        "watchos devicesupport", "tvos devicesupport", "macos devicesupport", "ios device logs", "userdata", "previews",
        "documents", "downloads", "desktop", "movies", "music", "pictures", "public", "applications", "sites",
        "mobile documents", "cloudstorage", "mobilesync", "backup", "diagnosticreports", "crashreporter",
        "node_modules", "build", "dist", "out", "target", "pods", "__pycache__", ".venv", "venv", ".gradle",
        ".npm", "_cacache", ".cargo", "registry", ".m2", "repository", ".cache", "go", "pkg", "mod", "sourcepackages",
        "index.noindex", "intermediates.noindex", "modulecache.noindex", "products", "trash", "tmp", "temp",
        "system", "users", "volumes", "private", "var", "usr", "opt", "homebrew", "fonts", "keychains", "mail",
        "photos library", "extensions", "plugins", "services", "frameworks", "shared", "data",
    ]

    /// Structural names that are kept in the pattern but are too generic to be worth searching for.
    static let quietStructuralNames: Set<String> = [
        "library", "users", "volumes", "private", "var", "usr", "opt", "system", "data", "shared", "services",
    ]

    /// File names that are generic markers rather than something the user named.
    static let genericFileNames: Set<String> = [
        "package.json", "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "podfile", "podfile.lock",
        "cargo.toml", "cargo.lock", "package.swift", "pyvenv.cfg", "cachedir.tag", ".ds_store", "info.plist",
        "settings.json", "docker.raw", "requirements.txt", "go.mod", "build.gradle", "pom.xml", "makefile",
    ]

    public let homeDirectory: String
    /// Lower-cased names of applications and tools that are safe to keep in a query.
    public let knownNames: Set<String>

    public init(homeDirectory: String = SystemPaths.realHomeDirectory.path, knownNames: [String] = []) {
        self.homeDirectory = PathUtilities.standardized(homeDirectory)
        var names = Set(knownNames.map { $0.lowercased() })
        names.formUnion(KnownOriginNames.all)
        self.knownNames = names
    }

    public func genericPattern(for path: String) -> String {
        redact(path).genericPattern
    }

    public func redact(_ path: String) -> Result {
        let standardized = PathUtilities.standardized(path)
        var components = standardized.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var redactions: [Redaction.Kind: Int] = [:]
        var insideHome = false

        // The home folder becomes "~", which removes the user name wherever it appears.
        let homeComponents = homeDirectory.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if components.count >= homeComponents.count,
           Array(components.prefix(homeComponents.count)).map({ $0.lowercased() }) == homeComponents.map({ $0.lowercased() }) {
            components.removeFirst(homeComponents.count)
            insideHome = true
            redactions[.userName, default: 0] += 1
        } else if components.count >= 2, components[0].lowercased() == "users", components[1].lowercased() != "shared" {
            components.removeFirst(2)
            insideHome = true
            redactions[.userName, default: 0] += 1
        }

        var patternComponents: [String] = []
        var applicationTerms: [String] = []
        var structuralTerms: [String] = []

        for (index, component) in components.enumerated() {
            let lower = component.lowercased()
            let isLast = index == components.count - 1
            let parent = index > 0 ? components[index - 1].lowercased() : ""
            let isApplicationPosition = ["application support", "caches", "containers", "group containers", "httpstorages", "webkit"].contains(parent)

            if looksLikeUniqueIdentifier(component) {
                patternComponents.append("<id>")
                redactions[.uniqueIdentifier, default: 0] += 1
                continue
            }
            if looksLikeVersion(component) {
                patternComponents.append("<version>")
                redactions[.versionName, default: 0] += 1
                continue
            }
            if Self.structuralNames.contains(lower) {
                patternComponents.append(component)
                if !Self.quietStructuralNames.contains(lower) { structuralTerms.append(component) }
                continue
            }
            if isApplicationPosition || looksLikeBundleIdentifier(component) || knownNames.contains(lower) {
                // Folder names chosen by an application, not by the user.
                let name = displayName(for: component)
                patternComponents.append(name)
                applicationTerms.append(name)
                continue
            }
            if isLast, let type = fileType(of: component) {
                patternComponents.append("<file>.\(type)")
                structuralTerms.append(L10n.format("redaction.fileType", "%@ file", type))
                redactions[.fileName, default: 0] += 1
                continue
            }
            if isLast, Self.genericFileNames.contains(lower) {
                patternComponents.append(component)
                structuralTerms.append(component)
                continue
            }
            patternComponents.append("<name>")
            redactions[.projectOrFolderName, default: 0] += 1
        }

        var terms = ["macOS"] + applicationTerms.uniqued() + structuralTerms.uniqued()
        if terms.count == 1 {
            terms.append(L10n.string("redaction.fallbackTerm", "folder"))
        }
        terms.append(L10n.string("redaction.purposeTerm", "safe to delete"))

        return Result(
            genericPattern: insideHome
                ? "~/" + patternComponents.joined(separator: "/")
                : "/" + patternComponents.joined(separator: "/"),
            terms: terms,
            redactions: redactions
                .map { Redaction(kind: $0.key, count: $0.value) }
                .sorted { $0.kind.rawValue < $1.kind.rawValue }
        )
    }

    func displayName(for component: String) -> String {
        if looksLikeBundleIdentifier(component), let last = component.split(separator: ".").last, last.count > 2 {
            return String(last)
        }
        return component
    }

    func looksLikeBundleIdentifier(_ component: String) -> Bool {
        let parts = component.split(separator: ".")
        return parts.count >= 3 && !component.contains(" ") && parts.allSatisfy { !$0.isEmpty }
    }

    func looksLikeUniqueIdentifier(_ component: String) -> Bool {
        if UUID(uuidString: component) != nil { return true }
        let stripped = component.replacingOccurrences(of: "-", with: "")
        if stripped.count >= 12, stripped.allSatisfy({ $0.isHexDigit }) { return true }
        // "MyApp-abcdefghijklmnopqrstuvwx" style Xcode build folders keep the readable half only.
        if let dash = component.lastIndex(of: "-") {
            let suffix = component[component.index(after: dash)...]
            if suffix.count >= 20, suffix.allSatisfy({ $0.isLetter && $0.isLowercase }) { return false }
        }
        return false
    }

    func looksLikeVersion(_ component: String) -> Bool {
        let head = component.split(separator: " ").first.map(String.init) ?? component
        let parts = head.split(separator: ".")
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    func fileType(of component: String) -> String? {
        let ext = PathUtilities.fileExtension(of: component)
        guard !ext.isEmpty, ext.count <= 6, !Self.genericFileNames.contains(component.lowercased()) else { return nil }
        return ext
    }
}

/// Names that are safe to keep in a privacy-preserving query because they identify software, not people.
enum KnownOriginNames {
    static let all: Set<String> = [
        "xcode", "safari", "chrome", "google", "firefox", "mozilla", "brave", "bravesoftware", "opera", "arc",
        "code", "cursor", "visual studio code", "jetbrains", "intellijidea", "pycharm", "webstorm", "android studio",
        "slack", "discord", "zoom", "spotify", "figma", "docker", "orbstack", "homebrew", "npm", "yarn", "pnpm",
        "pip", "poetry", "conda", "gradle", "maven", "cocoapods", "swiftpm", "flutter", "dart", "unity", "steam",
        "adobe", "microsoft", "microsoft edge", "teams", "onedrive", "dropbox", "notion", "obsidian", "postman",
        "insomnia", "sourcetree", "github desktop", "tower", "parallels", "vmware", "virtualbox", "utm",
    ]
}
