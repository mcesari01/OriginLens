import Foundation
import OriginLensClassification
import OriginLensCore

/// A representative synthetic home folder with caches, logs, developer artifacts, downloads, personal data,
/// credentials and edge cases (symbolic links, hard links, unreadable folders, sparse large files).
public struct SampleHome: Sendable {
    public let home: URL
    public let outsideTarget: URL
    /// Applications folder used by the uninstaller tests: `home/Applications`, the place macOS itself offers
    /// for per-user installs. It has to sit inside the home folder, because everything else under `/Users`
    /// belongs, as far as the protected-path policy is concerned, to another account.
    public let applications: URL

    public enum Path {
        public static let safariCache = "Library/Caches/com.apple.Safari"
        public static let chromeCache = "Library/Caches/com.google.Chrome"
        public static let activeCache = "Library/Caches/com.example.ActiveApp"
        public static let logs = "Library/Logs/ExampleApp"
        public static let diagnosticReports = "Library/Logs/DiagnosticReports"
        public static let derivedData = "Library/Developer/Xcode/DerivedData"
        public static let derivedDataProject = "Library/Developer/Xcode/DerivedData/Sample-abcdefghijklmnopqrstuvwxyzab"
        public static let archives = "Library/Developer/Xcode/Archives"
        public static let webProject = "Projects/web-app"
        public static let nodeModules = "Projects/web-app/node_modules"
        public static let pods = "Projects/ios-app/Pods"
        public static let cargoTarget = "Projects/rust-tool/target"
        public static let virtualEnvironment = "Projects/py-tool/.venv"
        public static let installer = "Downloads/ExampleInstaller.dmg"
        public static let archive = "Downloads/photos-export.zip"
        public static let downloadedPDF = "Downloads/Manual.pdf"
        public static let document = "Documents/Thesis.docx"
        public static let largeVideo = "Movies/Holiday.mov"
        public static let unknownLarge = "Stuff/blob.bin"
        public static let virtualMachine = "Parallels/Windows 11.pvm"
        public static let sshKey = ".ssh/id_ed25519"
        public static let keychain = "Library/Keychains/login.keychain-db"
        public static let preferences = "Library/Preferences/com.example.app.plist"
        public static let appSupport = "Library/Application Support/ExampleApp/Database.sqlite"
        public static let unreadable = "Private"
        public static let linkOutside = "Links/outside"
        public static let hardLinkA = "HardLinks/original.bin"
        public static let hardLinkB = "HardLinks/second-link.bin"
        public static let trashItem = ".Trash/old-file.txt"

        // Data belonging to the fixture application "ExampleApp" (com.example.app).
        public static let exampleAppCache = "Library/Caches/com.example.app"
        public static let exampleAppSavedState = "Library/Saved Application State/com.example.app.savedState"
        public static let exampleAppScripts = "Library/Application Scripts/com.example.app"
        /// A shared container for the fixture app. Not created by `build`: scans skip app containers by
        /// default, so the uninstaller tests create it themselves where it matters.
        public static let exampleAppGroupContainer = "Library/Group Containers/ABCDE12345.com.example.app"
        /// Named like the app's identifier plus more: must never be taken for the app's own data.
        public static let decoyCache = "Library/Caches/com.example.app-helper"
        /// Named like the app plus more: must never be taken for the app's own data either.
        public static let decoySupport = "Library/Application Support/ExampleApp Pro"
    }

    /// Identifiers and names of the applications in `applications`.
    public enum App {
        public static let exampleIdentifier = "com.example.app"
        public static let exampleName = "ExampleApp"
        public static let exampleVersion = "1.4.0"
        public static let activeIdentifier = "com.example.ActiveApp"
        public static let activeName = "ActiveApp"
    }

    /// Builds the sample home below `fixture`. Pass `includeUnreadable: false` when running as root
    /// (permissions do not apply) or inside environments where chmod is not permitted.
    @discardableResult
    public static func build(in fixture: FixtureBuilder, now: Date = Date(), includeUnreadable: Bool = true) throws -> SampleHome {
        let old = FixtureBuilder.daysAgo(120, from: now)
        let recent = FixtureBuilder.daysAgo(0.2, from: now)
        let megabyte = 1_048_576

        try fixture.directory("home")
        func home(_ path: String) -> String { "home/" + path }

        // Caches
        try fixture.file(home(Path.safariCache + "/WebKit/NetworkCache/Records/entry-1"), size: 3 * megabyte, modified: old)
        try fixture.file(home(Path.safariCache + "/Cache.db"), size: 2 * megabyte, modified: old)
        try fixture.file(home(Path.chromeCache + "/Default/Cache/data_1"), size: 2 * megabyte, modified: old)
        try fixture.file(home(Path.activeCache + "/state.bin"), size: 2 * megabyte, modified: recent)
        for directory in [Path.safariCache + "/WebKit/NetworkCache/Records", Path.safariCache + "/WebKit/NetworkCache", Path.safariCache + "/WebKit", Path.safariCache, Path.chromeCache + "/Default/Cache", Path.chromeCache + "/Default", Path.chromeCache] {
            try fixture.setModificationDate(old, for: home(directory))
        }

        // Logs
        try fixture.file(home(Path.logs + "/app.log"), size: 2 * megabyte, modified: old)
        try fixture.file(home(Path.diagnosticReports + "/ExampleApp-2026-01-01.ips"), size: 1 * megabyte + 10, modified: old)

        // Developer artifacts
        try fixture.file(home(Path.derivedDataProject + "/Build/Products/Debug/Sample.app/Contents/MacOS/Sample"), size: 4 * megabyte, modified: old)
        try fixture.file(home(Path.derivedDataProject + "/Index.noindex/DataStore/v5/units/unit"), size: 2 * megabyte, modified: old)
        try fixture.file(home(Path.archives + "/2026-01-01/Sample.xcarchive/Info.plist"), size: 1024, modified: old)
        try fixture.file(home(Path.archives + "/2026-01-01/Sample.xcarchive/Products/Sample.app/Contents/MacOS/Sample"), size: 2 * megabyte, modified: old)
        try fixture.file(home(Path.webProject + "/package.json"), contents: Data("{\"name\":\"web-app\"}".utf8))
        try fixture.file(home(Path.webProject + "/src/index.js"), contents: Data("console.log('hello')".utf8))
        try fixture.file(home(Path.nodeModules + "/left-pad/index.js"), size: 2 * megabyte, modified: old)
        try fixture.file(home(Path.nodeModules + "/.bin/placeholder"), size: 10, modified: old)
        try fixture.symbolicLink(home(Path.nodeModules + "/.bin/left-pad"), destination: "../left-pad/index.js")
        try fixture.file(home("Projects/ios-app/Podfile"), contents: Data("platform :ios".utf8))
        try fixture.file(home(Path.pods + "/Alamofire/Source/Session.swift"), size: 2 * megabyte, modified: old)
        try fixture.file(home("Projects/rust-tool/Cargo.toml"), contents: Data("[package]".utf8))
        try fixture.file(home(Path.cargoTarget + "/debug/rust-tool"), size: 3 * megabyte, modified: old)
        try fixture.file(home(Path.virtualEnvironment + "/pyvenv.cfg"), contents: Data("home = /usr/bin".utf8))
        try fixture.file(home(Path.virtualEnvironment + "/lib/python3.12/site-packages/pkg/module.so"), size: 2 * megabyte, modified: old)
        try fixture.directory(home("Projects/web-app/.git/objects"))
        try fixture.file(home("Projects/web-app/.git/HEAD"), contents: Data("ref: refs/heads/main".utf8))

        // Downloads
        try fixture.file(home(Path.installer), size: 5 * megabyte, modified: old)
        try fixture.file(home(Path.archive), size: 3 * megabyte, modified: old)
        try fixture.file(home(Path.downloadedPDF), size: 2 * megabyte, modified: old)

        // Personal data
        try fixture.file(home(Path.document), size: 2 * megabyte, modified: old)
        try fixture.file(home(Path.largeVideo), size: 60 * megabyte, modified: old, sparse: true)
        try fixture.file(home(Path.unknownLarge), size: 12 * megabyte, modified: old)
        try fixture.file(home(Path.virtualMachine + "/harddisk.hdd"), size: 3 * megabyte, modified: old)

        // Sensitive and protected locations
        try fixture.file(home(Path.sshKey), size: 512)
        try fixture.file(home(Path.keychain), size: 2 * megabyte)
        try fixture.file(home(Path.preferences), size: 1 * megabyte + 1)
        try fixture.file(home(Path.appSupport), size: 2 * megabyte)

        // The fixture application and the data it left behind. Every item stays below the suggestion
        // threshold (1 MB) so the rest of the fixture keeps behaving exactly as before.
        try fixture.file(home(Path.exampleAppCache + "/data.bin"), size: 262_144, modified: old)
        try fixture.file(home(Path.exampleAppSavedState + "/windows.data"), size: 8_192, modified: old)
        try fixture.file(home(Path.exampleAppScripts + "/helper.scpt"), size: 512, modified: old)
        try fixture.file(home(Path.decoyCache + "/other.bin"), size: 65_536, modified: old)
        try fixture.file(home(Path.decoySupport + "/other.db"), size: 65_536, modified: old)

        let applications = try fixture.directory(home("Applications"))
        try applicationBundle(
            in: fixture, at: home("Applications/ExampleApp.app"),
            identifier: App.exampleIdentifier, name: App.exampleName, version: App.exampleVersion, size: 524_288
        )
        try applicationBundle(
            in: fixture, at: home("Applications/ActiveApp.app"),
            identifier: App.activeIdentifier, name: App.activeName, version: "2.0", size: 262_144
        )

        // Trash contents are never suggested
        try fixture.file(home(Path.trashItem), size: 2 * megabyte, modified: old)

        // Edge cases
        let outside = try fixture.directory("outside-scope")
        try fixture.file("outside-scope/secret.bin", size: 8 * megabyte)
        try fixture.symbolicLink(home(Path.linkOutside), destination: outside.path)
        try fixture.file(home(Path.hardLinkA), size: 2 * megabyte)
        try fixture.hardLink(home(Path.hardLinkB), to: home(Path.hardLinkA))
        try fixture.setDirectoryModificationDates(under: "home", to: old, except: [home(Path.activeCache)])
        if includeUnreadable {
            try fixture.file(home(Path.unreadable + "/diary.txt"), size: 1024)
            try fixture.makeUnreadable(home(Path.unreadable))
        }

        return SampleHome(home: fixture.url("home"), outsideTarget: outside, applications: applications)
    }

    /// Writes a minimal but real application bundle: `Contents/Info.plist` plus an executable of the given
    /// size, which is all `Bundle` and the uninstaller need.
    @discardableResult
    public static func applicationBundle(
        in fixture: FixtureBuilder,
        at relativePath: String,
        identifier: String,
        name: String,
        version: String,
        size: Int
    ) throws -> URL {
        let info: [String: Any] = [
            "CFBundleIdentifier": identifier,
            "CFBundleName": name,
            "CFBundleExecutable": name,
            "CFBundleShortVersionString": version,
            "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try fixture.file(relativePath + "/Contents/Info.plist", contents: data)
        try fixture.file(relativePath + "/Contents/MacOS/" + name, size: size)
        return fixture.url(relativePath)
    }
}

extension ClassificationEngine {
    /// Engine for fixtures in the temporary directory: `/private` and `/var` are removed from the protected system
    /// roots because temporary folders live there.
    public static func forFixture(home: URL) -> ClassificationEngine {
        ClassificationEngine(
            homeDirectory: home,
            systemRoots: ProtectedPathPolicy.defaultSystemRoots.filter { $0 != "/private" && $0 != "/var" }
        )
    }
}
