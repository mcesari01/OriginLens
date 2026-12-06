@testable import OriginLensClassification
import OriginLensCore
import XCTest

/// Rule-matching tests run against synthetic paths only (no file system access).
final class StandardRulesTests: XCTestCase {
    static let home = "/Users/tester"
    let engine = ClassificationEngine(homeDirectory: URL(fileURLWithPath: StandardRulesTests.home))
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    struct Expectation {
        var rule: String?
        var category: FileCategory
        var safety: SafetyLevel
    }

    /// Classifies a path, applying ancestors first so inheritance works exactly as during a scan.
    func classify(
        _ relativePath: String,
        kind: NodeKind = .directory,
        parentMarkers: ProjectMarkers = [],
        ownMarkers: ProjectMarkers? = nil,
        size: Int64 = 50 * 1_048_576,
        absolute: Bool = false
    ) -> CompactClassification {
        let fullPath = absolute ? relativePath : Self.home + "/" + relativePath
        let start = absolute ? "/" : Self.home
        let components = PathUtilities.relativeComponents(of: fullPath, to: start) ?? []
        var inherited: CompactClassification?
        var path = start
        for component in components.dropLast() {
            path = PathUtilities.appending(component, to: path)
            let context = ClassificationContext(location: engine.location(for: path), kind: .directory, flags: [.directory])
            let result = engine.classify(context, now: now)
            inherited = ClassificationEngine.inheritance(for: result, parentInherited: inherited)
        }
        let flags: NodeFlags = kind == .file ? [] : (kind == .package ? [.directory, .package] : [.directory])
        let context = ClassificationContext(
            location: engine.location(for: fullPath), kind: kind, flags: flags, logicalSize: size, allocatedSize: size,
            parentMarkers: parentMarkers, ownMarkers: ownMarkers, inherited: inherited
        )
        return engine.classify(context, now: now)
    }

    func ruleID(_ classification: CompactClassification) -> String? {
        engine.catalog.rule(at: classification.ruleIndex)?.id
    }

    func expect(
        _ relativePath: String,
        kind: NodeKind = .directory,
        parentMarkers: ProjectMarkers = [],
        ownMarkers: ProjectMarkers? = nil,
        size: Int64 = 50 * 1_048_576,
        absolute: Bool = false,
        rule: String?,
        category: FileCategory,
        safety: SafetyLevel,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let result = classify(relativePath, kind: kind, parentMarkers: parentMarkers, ownMarkers: ownMarkers, size: size, absolute: absolute)
        XCTAssertEqual(ruleID(result), rule, "rule for \(relativePath)", file: file, line: line)
        XCTAssertEqual(result.category, category, "category for \(relativePath)", file: file, line: line)
        XCTAssertEqual(result.safety, safety, "safety for \(relativePath)", file: file, line: line)
    }

    // MARK: Caches and browser data

    func testBrowserCaches() {
        expect("Library/Caches/com.apple.Safari", rule: "cache.safari", category: .browserData, safety: .lowRisk)
        expect("Library/Caches/com.google.Chrome", rule: "cache.chromium-browsers", category: .browserData, safety: .lowRisk)
        expect("Library/Caches/Google/Chrome", rule: "cache.browser-nested", category: .browserData, safety: .lowRisk)
        expect("Library/Application Support/Google/Chrome/Default/Cache", rule: "cache.browser-profile", category: .browserData, safety: .lowRisk)
        expect("Library/Application Support/Google/Chrome/Default/Bookmarks", kind: .file, rule: "appsupport.folder", category: .applicationSupport, safety: .highRisk)
    }

    func testGenericAndToolCaches() {
        expect("Library/Caches/com.example.App", rule: "cache.user", category: .caches, safety: .lowRisk)
        expect("Library/Caches/com.example.App/data/blob.bin", kind: .file, rule: "cache.user", category: .caches, safety: .lowRisk)
        expect("Library/Caches/Homebrew", rule: "cache.package-managers", category: .packageManagerCaches, safety: .lowRisk)
        expect(".npm/_cacache", rule: "dev.home-package-caches", category: .packageManagerCaches, safety: .lowRisk)
        expect(".cache/pip", rule: "cache.package-managers", category: .packageManagerCaches, safety: .lowRisk)
        expect("Library/Application Support/Slack/Cache", rule: "cache.electron-app", category: .caches, safety: .lowRisk)
        expect("Library/Containers/com.example.App/Data/Library/Caches", rule: "cache.sandboxed-app", category: .caches, safety: .lowRisk)
        expect("Work/tool-cache", ownMarkers: .cachedirTag, rule: "cache.cachedir-tag", category: .caches, safety: .lowRisk)
        expect("Library/Saved Application State/com.example.App.savedState", rule: "library.saved-state", category: .caches, safety: .lowRisk)
    }

    func testCacheInheritanceDoesNotLetFallbackRulesWin() {
        expect("Library/Caches/com.example.App/preview.pdf", kind: .file, rule: "cache.user", category: .caches, safety: .lowRisk)
        let inherited = classify("Library/Caches/com.example.App/preview.pdf", kind: .file)
        XCTAssertTrue(inherited.traits.contains(.inherited))
        XCTAssertFalse(inherited.traits.contains(.directMatch))
    }

    // MARK: Logs and temporary files

    func testLogsAndCrashReports() {
        expect("Library/Logs/com.example.App", rule: "logs.user", category: .logs, safety: .lowRisk)
        expect("Library/Logs/DiagnosticReports", rule: "logs.diagnostic-reports", category: .crashReports, safety: .lowRisk)
        expect("Projects/server/output.log", kind: .file, rule: "logs.file", category: .logs, safety: .reviewRequired)
        expect("Projects/server/tiny.log", kind: .file, size: 1_024, rule: nil, category: .unknown, safety: .unknown)
        expect("Downloads/video.mp4.crdownload", kind: .file, rule: "temp.incomplete-download", category: .temporaryFiles, safety: .reviewRequired)
    }

    func testLowerPriorityRulesInsideAppSupportAreClampedToContainerSafety() {
        let result = classify("Library/Application Support/Example/debug.log", kind: .file)
        XCTAssertEqual(ruleID(result), "logs.file")
        XCTAssertEqual(result.safety, .highRisk, "A log inside application data must not be more permissive than the container")
    }

    // MARK: Developer artifacts

    func testXcodeArtifacts() {
        expect("Library/Developer/Xcode/DerivedData", rule: "dev.xcode.derived-data", category: .developerArtifacts, safety: .lowRisk)
        expect("Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyz", rule: "dev.xcode.derived-data.project", category: .developerArtifacts, safety: .lowRisk)
        expect("Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyz/Build/Products", rule: "dev.xcode.derived-data.products", category: .developerArtifacts, safety: .lowRisk)
        expect("Library/Developer/Xcode/Archives", rule: "dev.xcode.archives", category: .developerArtifacts, safety: .reviewRequired)
        expect("Library/Developer/Xcode/iOS DeviceSupport", rule: "dev.xcode.device-support", category: .developerArtifacts, safety: .lowRisk)
        expect("Library/Developer/CoreSimulator/Devices", rule: "dev.simulator.devices", category: .developerArtifacts, safety: .reviewRequired)
        expect("Library/Developer/Toolchains", rule: "dev.toolchains", category: .developerArtifacts, safety: .highRisk)
    }

    func testDependencyFoldersNeedProjectEvidenceForHighConfidence() {
        let withManifest = classify("Projects/web/node_modules", parentMarkers: .packageJSON)
        XCTAssertEqual(ruleID(withManifest), "dev.node-modules.project")
        XCTAssertEqual(withManifest.confidencePercent, 95)
        let withoutManifest = classify("Projects/web/node_modules")
        XCTAssertEqual(ruleID(withoutManifest), "dev.node-modules")
        XCTAssertLessThan(withoutManifest.confidencePercent, withManifest.confidencePercent)

        expect("Projects/ios/Pods", parentMarkers: .podfile, rule: "dev.cocoapods.pods", category: .developerArtifacts, safety: .lowRisk)
        expect("Projects/ios/Pods", rule: nil, category: .unknown, safety: .unknown)
        expect("Projects/tool/target", parentMarkers: .cargo, rule: "dev.build.rust-maven", category: .buildOutputs, safety: .lowRisk)
        expect("Projects/tool/target", rule: nil, category: .unknown, safety: .unknown)
        expect("Projects/pkg/.build", parentMarkers: .swiftPackage, rule: "dev.build.swiftpm", category: .buildOutputs, safety: .lowRisk)
        expect("Projects/android/build", parentMarkers: .gradle, rule: "dev.build.gradle", category: .buildOutputs, safety: .lowRisk)
        expect("Projects/site/.next", parentMarkers: .packageJSON, rule: "dev.build.javascript", category: .buildOutputs, safety: .lowRisk)
        expect("Projects/site/dist", parentMarkers: .packageJSON, rule: "dev.build.javascript-dist", category: .buildOutputs, safety: .reviewRequired)
        expect("Projects/py/.venv", ownMarkers: .pythonVirtualEnvironment, rule: "dev.python.virtualenv", category: .developerArtifacts, safety: .reviewRequired)
        expect("Projects/py/__pycache__", rule: "dev.python.caches", category: .buildOutputs, safety: .lowRisk)
        expect("Projects/game/Library", parentMarkers: .unityProject, rule: "dev.unity-library", category: .buildOutputs, safety: .lowRisk)
    }

    func testSourceControlAndSourceCodeAreNeverDisposable() {
        expect("Projects/web/.git", rule: "userdata.git-repository", category: .userData, safety: .highRisk)
        expect("Projects/web/src/main.swift", kind: .file, size: 10_000, rule: "userdata.source-code", category: .userData, safety: .highRisk)
        expect("Projects/web/data.sqlite", kind: .file, rule: "userdata.databases", category: .userData, safety: .highRisk)
    }

    // MARK: Downloads, installers, archives, media

    func testDownloads() {
        expect("Downloads/App.dmg", kind: .file, rule: "installer.downloads", category: .oldInstallers, safety: .reviewRequired)
        expect("Downloads/nested/Tool.pkg", kind: .file, rule: "installer.downloads", category: .oldInstallers, safety: .reviewRequired)
        expect("Downloads/export.zip", kind: .file, rule: "archive.downloads", category: .archives, safety: .reviewRequired)
        expect("Downloads/Manual.pdf", kind: .file, rule: "downloads.document", category: .documents, safety: .reviewRequired)
        expect("Downloads/Copied.app", kind: .package, rule: "apps.bundle.downloads", category: .applications, safety: .reviewRequired)
        expect("Downloads/random-folder", rule: "downloads.item", category: .downloads, safety: .reviewRequired)
        expect("Library/iTunes/iPhone Software Updates/iPhone.ipsw", kind: .file, rule: "installer.firmware", category: .oldInstallers, safety: .lowRisk)
    }

    func testLargeFilesAreNotDisposableWithoutEvidence() {
        expect("Movies/Holiday.mov", kind: .file, size: 4_000_000_000, rule: "media.large", category: .largeMedia, safety: .highRisk)
        expect("Stuff/huge.bin", kind: .file, size: 40_000_000_000, rule: nil, category: .unknown, safety: .unknown)
        expect("Archives/backup-2019.tar.gz", kind: .file, size: 900_000_000, rule: "archive.other", category: .archives, safety: .reviewRequired)
        expect("VMs/Windows.pvm", kind: .package, rule: "vm.bundles", category: .virtualMachines, safety: .highRisk)
    }

    // MARK: Applications, settings, personal data and protection

    func testApplicationsAndSettings() {
        expect("/Applications/Example.app", kind: .package, absolute: true, rule: "apps.bundle.applications", category: .applications, safety: .highRisk)
        expect("/Applications/Safari.app", kind: .package, absolute: true, rule: "apps.bundle.applications", category: .applications, safety: .protected)
        expect("Library/Preferences/com.example.plist", kind: .file, rule: "settings.preferences", category: .applicationSupport, safety: .highRisk)
        expect("Library/Application Support/Example", rule: "appsupport.folder", category: .applicationSupport, safety: .highRisk)
        expect("Library/Containers/com.example.App", rule: "appsupport.sandbox-container", category: .applicationSupport, safety: .highRisk)
        expect("Library/Application Support/MobileSync/Backup", rule: "userdata.ios-backups", category: .userData, safety: .highRisk)
        expect("Pictures/Photos Library.photoslibrary", kind: .package, rule: "userdata.photos-library", category: .userData, safety: .highRisk)
        expect("Documents/Thesis.docx", kind: .file, rule: "documents.file", category: .documents, safety: .highRisk)
        expect("Documents/Folder", rule: "location.documents", category: .documents, safety: .highRisk)
        expect(".Trash/old.txt", kind: .file, rule: "trash.contents", category: .trash, safety: .reviewRequired)
    }

    func testHardProtectionsOverrideEveryRule() {
        expect(".ssh/id_ed25519", kind: .file, size: 400, rule: nil, category: .userData, safety: .protected)
        expect("Library/Keychains/login.keychain-db", kind: .file, rule: nil, category: .userData, safety: .protected)
        expect("Library/Caches/com.example.App/secrets/.env", kind: .file, size: 400, rule: "cache.user", category: .caches, safety: .protected)
        expect("/System/Library/Caches/com.apple.x", absolute: true, rule: nil, category: .systemData, safety: .protected)
        expect("/private/var/folders/xy/cache", absolute: true, rule: nil, category: .systemData, safety: .protected)
        expect("Library/Caches", rule: nil, category: .caches, safety: .protected)
        expect("Downloads", rule: nil, category: .downloads, safety: .protected)
    }

    func testUnknownItemsDefaultToUnknownSafety() {
        let result = classify("Random/Folder")
        XCTAssertEqual(result, .unclassified)
        XCTAssertGreaterThanOrEqual(result.safety, .reviewRequired)
    }

    // MARK: Catalog invariants

    func testCatalogInvariants() {
        let catalog = RuleCatalog.standard
        XCTAssertEqual(Set(catalog.rules.map(\.id)).count, catalog.rules.count, "Rule identifiers must be unique")
        XCTAssertLessThan(catalog.rules.count, Int(UInt16.max))
        for rule in catalog.rules {
            XCTAssertFalse(rule.explanationTemplate.isEmpty, rule.id)
            XCTAssertFalse(rule.evidence.isEmpty, "\(rule.id) must state its evidence")
            XCTAssertFalse(rule.categoryPath.isEmpty, rule.id)
            XCTAssertTrue((0...1).contains(rule.confidence), rule.id)
            XCTAssertLessThanOrEqual(
                rule.action.permissiveness, RecommendedAction.mostPermissive(for: rule.safety).permissiveness, rule.id
            )
            if let parent = rule.refines {
                XCTAssertNotNil(catalog.rule(withID: parent), "\(rule.id) refines unknown rule \(parent)")
            }
            if rule.safety <= .lowRisk {
                XCTAssertTrue(rule.reproducible || rule.category == .logs || rule.category == .crashReports || rule.category == .oldInstallers,
                              "\(rule.id): low-risk rules must describe regenerable data")
            }
            XCTAssertEqual(catalog.rule(at: catalog.ruleIndex(of: rule.id)!)?.id, rule.id)
        }
        let reference = catalog.markdownReference()
        for rule in catalog.rules {
            XCTAssertTrue(reference.contains("`\(rule.id)`"))
        }
    }

    func testNoRuleMarksUserContentLocationsAsRegenerable() {
        for path in ["Documents/a", "Desktop/a", "Pictures/a", "Music/a", "Movies/a", "Library/Mobile Documents/com~apple~CloudDocs/a"] {
            let result = classify(path, kind: .file, size: 100_000_000)
            XCTAssertGreaterThanOrEqual(result.safety, .highRisk, path)
        }
    }

    func testChildRuleFilterMatchesUnfilteredEvaluation() {
        let samples: [(String, NodeKind)] = [
            ("Library/Caches/com.apple.Safari", .directory), ("Library/Logs/App", .directory), ("Downloads/App.dmg", .file),
            ("Library/Application Support/Slack/Cache", .directory), ("Projects/a/b.mov", .file), (".Trash/x", .file),
            ("Library/Containers/com.x/Data/tmp", .directory), ("Documents/x.txt", .file),
        ]
        for (relative, kind) in samples {
            let path = Self.home + "/" + relative
            let parent = engine.location(for: (path as NSString).deletingLastPathComponent)
            let context = ClassificationContext(location: engine.location(for: path), kind: kind, flags: kind == .file ? [] : [.directory], logicalSize: 60_000_000, allocatedSize: 60_000_000)
            XCTAssertEqual(
                engine.catalog.firstTopLevelMatch(for: context, filter: engine.catalog.childRuleFilter(for: parent))?.rule.id,
                engine.catalog.firstTopLevelMatch(for: context)?.rule.id,
                relative
            )
        }
    }
}

final class PathPatternTests: XCTestCase {
    func components(_ path: String) -> [String] {
        path.lowercased().split(separator: "/").map(String.init)
    }

    func testAnchorsWildcardsAndCase() {
        let home = 2
        XCTAssertTrue(PathPattern("~/Library/Caches/*").matches(components: components("/Users/me/library/CACHES/x"), homeComponentCount: home))
        XCTAssertFalse(PathPattern("~/Library/Caches/*").matches(components: components("/Users/me/Library/Caches"), homeComponentCount: home))
        XCTAssertFalse(PathPattern("~/Library/Caches/*").matches(components: components("/Users/me/Library/Caches/x/y"), homeComponentCount: home))
        XCTAssertFalse(PathPattern("~/Library/Caches/*").matches(components: components("/Library/Caches/x"), homeComponentCount: nil))
        XCTAssertTrue(PathPattern("**/node_modules").matches(components: components("/a/b/node_modules"), homeComponentCount: nil))
        XCTAssertTrue(PathPattern("**/*.app").matches(components: components("/Applications/Tools/Example.app"), homeComponentCount: nil))
        XCTAssertTrue(PathPattern("**/cmake-build-*").matches(components: components("/p/cmake-build-debug"), homeComponentCount: nil))
        XCTAssertTrue(PathPattern("~/Downloads/**").matches(components: components("/Users/me/Downloads"), homeComponentCount: home))
        XCTAssertTrue(PathPattern("/Applications/*.app").matches(components: components("/Applications/A.app"), homeComponentCount: nil))
        XCTAssertFalse(PathPattern("/Applications/*.app").matches(components: components("/Applications/A.app/Contents"), homeComponentCount: nil))
    }

    func testChildFeasibility() {
        let pattern = PathPattern("~/Library/Containers/*/Data/Library/Caches")
        XCTAssertTrue(pattern.couldMatchChild(ofComponents: components("/Users/me/Library/Containers/com.x/Data/Library"), homeComponentCount: 2))
        XCTAssertFalse(pattern.couldMatchChild(ofComponents: components("/Users/me/Documents"), homeComponentCount: 2))
        XCTAssertEqual(PathPattern("**/node_modules").finalLiteral, "node_modules")
        XCTAssertNil(PathPattern("~/Library/Caches/*").finalLiteral)
    }
}
