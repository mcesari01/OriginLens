import Foundation
import OriginLensCore

/// Accumulates `ProjectMarkers` while a directory listing is enumerated.
public struct MarkerAccumulator: Sendable {
    public private(set) var markers: ProjectMarkers = []
    private var sawAssets = false
    private var sawProjectSettings = false

    public init() {}

    static let exactNames: [String: ProjectMarkers] = [
        "package.json": .packageJSON,
        "podfile": .podfile,
        "build.gradle": .gradle, "build.gradle.kts": .gradle, "settings.gradle": .gradle,
        "settings.gradle.kts": .gradle, "gradlew": .gradle,
        "cargo.toml": .cargo,
        "package.swift": .swiftPackage,
        "pom.xml": .maven,
        "pubspec.yaml": .dartPubspec,
        "cmakelists.txt": .cmake,
        "makefile": .makefile, "gnumakefile": .makefile,
        "pyproject.toml": .python, "setup.py": .python, "requirements.txt": .python, "pipfile": .python, "setup.cfg": .python,
        "gemfile": .ruby,
        "go.mod": .goModule,
        ".git": .gitRepository, ".hg": .gitRepository, ".svn": .gitRepository,
        "pyvenv.cfg": .pythonVirtualEnvironment,
        "composer.json": .composer,
        "cachedir.tag": .cachedirTag,
        "next.config.js": .nextConfig, "next.config.mjs": .nextConfig, "next.config.ts": .nextConfig,
    ]

    static let databaseExtensions: Set<String> = ["sqlite", "sqlite3", "db", "realm", "sqlitedb", "sqlite-wal"]

    /// Observes one entry of the directory. `name` is the on-disk name.
    public mutating func observe(name: String, isDirectory: Bool) {
        // Every marker name is short; skip lower-casing long names entirely.
        guard name.utf8.count <= 64 else { return }
        let lower = name.lowercased()
        if let marker = Self.exactNames[lower] {
            markers.insert(marker)
        }
        if isDirectory {
            if lower.hasSuffix(".xcodeproj") || lower.hasSuffix(".xcworkspace") { markers.insert(.xcodeProject) }
            if lower == "assets" { sawAssets = true }
            if lower == "projectsettings" { sawProjectSettings = true }
            if sawAssets && sawProjectSettings { markers.insert(.unityProject) }
            return
        }
        if lower.hasSuffix(".csproj") || lower.hasSuffix(".sln") || lower.hasSuffix(".fsproj") {
            markers.insert(.dotnet)
        }
        if ProtectedPathPolicy.looksLikeCredentials(name: lower) {
            markers.insert(.sensitiveFile)
        }
        let ext = PathUtilities.fileExtension(of: lower)
        if !ext.isEmpty && Self.databaseExtensions.contains(ext) {
            markers.insert(.databaseFile)
        }
    }

    /// Flags to propagate to ancestors, derived from the markers.
    public var propagatingFlags: NodeFlags {
        var flags: NodeFlags = []
        if markers.contains(.sensitiveFile) { flags.insert(.containsSensitiveItems) }
        if markers.contains(.gitRepository) { flags.insert(.containsSourceControl) }
        if markers.contains(.databaseFile) { flags.insert(.containsDatabase) }
        return flags
    }
}
