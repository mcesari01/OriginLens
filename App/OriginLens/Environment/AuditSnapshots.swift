#if DEBUG
import AppKit
import OriginLensCore
import OriginLensKnowledge
import OriginLensScanner
import SwiftUI

/// Debug-only: renders every screen and state that a content audit needs, including the ones that are
/// normally behind a sheet, a settings tab or a transient state.
///
/// It changes nothing in the interface — it drives the same model the user drives, then photographs the
/// window. Run with:
///
///     OriginLens -OriginLensUITestMode -OriginLensSnapshotDirectory <dir> -OriginLensAuditSnapshots
///                [-OriginLensAuditStage main|rest|history|progress|empty|expanded|onboarding]
@MainActor
enum AuditSnapshots {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-OriginLensAuditSnapshots")
    }

    static var stage: String {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-OriginLensAuditStage"), arguments.indices.contains(index + 1) else {
            return "main"
        }
        return arguments[index + 1]
    }

    private static var mainWindow: NSWindow?
    private static var started = false

    static func run(model: AppModel, directory: URL, appearance: String) {
        guard !started else { return }
        started = true
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            mainWindow = NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
            switch stage {
            case "progress": await captureScanProgress(model: model, directory: directory, appearance: appearance)
            case "empty": await captureEmptyStates(model: model, directory: directory, appearance: appearance)
            case "rest": await captureRest(model: model, directory: directory, appearance: appearance)
            case "history": await captureHistory(model: model, directory: directory, appearance: appearance)
            case "expanded": await captureExpanded(model: model, directory: directory, appearance: appearance)
            case "onboarding": await captureOnboarding(model: model, directory: directory, appearance: appearance)
            case "showcase": await captureShowcase(model: model, directory: directory, appearance: appearance)
            default: await captureMain(model: model, directory: directory, appearance: appearance)
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: Stages

    private static func captureScanProgress(model: AppModel, directory: URL, appearance: String) async {
        model.settings.settings.hasCompletedOnboarding = true
        await settle(0.8)
        model.startScan(kind: .home)
        await settle(1.6)
        capture("a02-scan-progress", in: directory, appearance: appearance)
        model.scan.cancel()
        await settle(0.6)
        capture("a02b-scan-cancelled", in: directory, appearance: appearance)
    }

    private static func captureEmptyStates(model: AppModel, directory: URL, appearance: String) async {
        model.settings.settings.hasCompletedOnboarding = true
        await settle(0.8)
        capture("b01-dashboard-before-scan", in: directory, appearance: appearance)
        model.section = .suggestions
        await settle(0.6)
        capture("b02-suggestions-before-scan", in: directory, appearance: appearance)
        model.section = .explorer
        await settle(0.6)
        capture("b03-explorer-before-scan", in: directory, appearance: appearance)
        model.section = .duplicates
        await settle(0.6)
        capture("b04-duplicates-before-scan", in: directory, appearance: appearance)
        model.section = .review
        await settle(0.6)
        capture("b05-review-empty", in: directory, appearance: appearance)
        model.section = .history
        await settle(0.6)
        capture("b06-history-empty", in: directory, appearance: appearance)
        model.startScan(kind: .home)
        await waitForScan(model)
        model.section = .suggestions
        await settle(1.2)
        capture("b07-suggestions-empty-home", in: directory, appearance: appearance)
    }

    private static func captureMain(model: AppModel, directory: URL, appearance: String) async {
        await settle(1.2)
        if !model.settings.settings.hasCompletedOnboarding {
            capture("a01-onboarding", in: directory, appearance: appearance)
            model.settings.settings.hasCompletedOnboarding = true
            await settle(0.8)
        }

        model.startScan(kind: .home)
        await waitForScan(model)
        model.section = .overview
        await settle(1.2)
        capture("a03-dashboard", in: directory, appearance: appearance)

        model.section = .explorer
        await settle(1.0)
        capture("a04-explorer-map", in: directory, appearance: appearance)

        let home = model.environment.homeDirectory
        if let tree = model.scan.tree {
            if let library = tree.nodeID(forPath: home.appendingPathComponent("Library").path) {
                model.explorer.drill(into: library, tree: tree, sizeMode: .allocated, revision: model.scan.treeRevision)
            }
            if let safari = tree.nodeID(forPath: home.appendingPathComponent("Library/Caches/com.apple.Safari").path) {
                model.show(safari)
                await settle(1.6)
                capture("a05-inspector-cache", in: directory, appearance: appearance)
                await captureHosted(
                    "a06-inspector-why", in: directory, appearance: appearance, width: 440, height: 1_700,
                    title: "Why does OriginLens think this?"
                ) { NodeInspectorView().environment(model).frame(width: 440) }
            }
            if let documents = tree.nodeID(forPath: home.appendingPathComponent("Documents").path) {
                model.show(documents)
                await settle(1.2)
                capture("a07-inspector-protected", in: directory, appearance: appearance)
            }
        }
        model.explorer.mode = .list
        await settle(1.0)
        capture("a08-explorer-list", in: directory, appearance: appearance)
        model.explorer.mode = .map

        model.section = .suggestions
        await settle(1.5)
        capture("a09-suggestions", in: directory, appearance: appearance)

        for candidate in model.suggestions.allCandidates where ["com.apple.Safari", "node_modules", "ExampleInstaller.dmg"].contains(candidate.name) {
            model.addToReview(candidate)
        }
        model.section = .review
        await settle(3.5)
        capture("a10-cleanup-review", in: directory, appearance: appearance)

        await model.cleanup.runDryRun()
        await settle(1.5)
        capture("a11-dry-run-result", in: directory, appearance: appearance)

        model.cleanup.isConfirmed = true
        await model.cleanup.execute()
        await settle(1.5)
        capture("a12-cleanup-success", in: directory, appearance: appearance)

    }

    /// The second half of the walkthrough. Each screen gets a fresh window: one window driven through a
    /// dozen section changes trips the macOS 26+ "Update Constraints in Window" loop.
    private static func captureRest(model: AppModel, directory: URL, appearance: String) async {
        model.settings.settings.hasCompletedOnboarding = true
        model.startScan(kind: .home)
        await waitForScan(model)
        for candidate in model.suggestions.allCandidates where ["com.apple.Safari", "node_modules"].contains(candidate.name) {
            model.addToReview(candidate)
        }
        await model.cleanup.runDryRun()
        model.cleanup.isConfirmed = true
        await model.cleanup.execute()

        model.section = .uninstall
        await model.uninstall.loadApplications()
        if let application = model.uninstall.applications.first(where: { $0.bundleIdentifier == "com.example.app" }) {
            await model.uninstall.select(application)
        }
        await captureRoot("a14-uninstall", section: .uninstall, model: model, directory: directory, appearance: appearance)
        await captureRoot(
            "a15-narrow-uninstall", section: .uninstall, model: model, directory: directory, appearance: appearance,
            width: 1_040, height: 640
        )

        await captureRoot("a16-diagnostics", section: .diagnostics, model: model, directory: directory, appearance: appearance)
        await captureRoot("a09b-suggestions-narrow", section: .suggestions, model: model, directory: directory, appearance: appearance, width: 1_040, height: 640)
        await captureRoot("a03b-dashboard-narrow", section: .overview, model: model, directory: directory, appearance: appearance, width: 1_040, height: 640)

        await captureHosted("a17-settings-general", in: directory, appearance: appearance, width: 560, height: 560, title: "Settings") {
            SettingsView().environment(model)
        }
        await captureHosted("a18-settings-knowledge", in: directory, appearance: appearance, width: 560, height: 640, title: "Knowledge") {
            KnowledgeSettings().environment(model).frame(width: 560)
        }
        await captureHosted("a19-knowledge-sources", in: directory, appearance: appearance, width: 620, height: 640, title: "Sources") {
            KnowledgeSourcesSheet(pack: model.knowledge.base.pack).environment(model)
        }
        let searchRequest = CommunitySearchQueryBuilder(homeDirectory: model.environment.homeDirectory.path)
            .request(for: model.environment.homeDirectory.appendingPathComponent("Library/Caches/com.apple.Safari").path)
        await captureHosted("a20-community-search", in: directory, appearance: appearance, width: 620, height: 640, title: "Search community sources") {
            CommunitySearchSheet(request: searchRequest).environment(model)
        }
        if let scope = model.scope(for: .home) {
            model.accessRequest = AccessRequest(scope: scope)
            await captureRoot("a21-access-request", section: .overview, model: model, directory: directory, appearance: appearance)
            model.accessRequest = nil
        }

        // Last on purpose: this screen currently trips the macOS 26+ constraint loop, so anything after it
        // would never be captured. Keep this as a capture-only detail, outside the product screenshots.
        await captureRoot("a13-history", section: .history, model: model, directory: directory, appearance: appearance)
    }

    /// The second level of the interface: the same screens with their disclosures open. Run with
    /// `-OriginLensExpandDisclosures` so the views start expanded.
    private static func captureExpanded(model: AppModel, directory: URL, appearance: String) async {
        model.settings.settings.hasCompletedOnboarding = true
        model.startScan(kind: .home)
        await waitForScan(model)

        if let tree = model.scan.tree,
           let safari = tree.nodeID(forPath: model.environment.homeDirectory.appendingPathComponent("Library/Caches/com.apple.Safari").path) {
            model.section = .explorer
            model.show(safari)
            await settle(2.0)
            capture("c01-inspector-open", in: directory, appearance: appearance)
            await captureHosted(
                "c02-inspector-open-full", in: directory, appearance: appearance, width: 440, height: 1_500,
                title: "Why? and Show details, open"
            ) { NodeInspectorView().environment(model).frame(width: 440) }
        }

        await captureRoot("c03-suggestions-row-open", section: .suggestions, model: model, directory: directory, appearance: appearance)

        model.section = .uninstall
        await model.uninstall.loadApplications()
        if let application = model.uninstall.applications.first(where: { $0.bundleIdentifier == "com.example.app" }) {
            await model.uninstall.select(application)
        }
        await captureRoot("c04-uninstall-rows-open", section: .uninstall, model: model, directory: directory, appearance: appearance)

        await captureHosted("c05-settings-knowledge-open", in: directory, appearance: appearance, width: 560, height: 700, title: "Knowledge") {
            KnowledgeSettings().environment(model).frame(width: 560)
        }
        model.settings.settings.hasCompletedOnboarding = false
        await captureRoot("c06-onboarding-open", section: .overview, model: model, directory: directory, appearance: appearance, height: 900)
    }

    /// History on its own. Several hosted windows in one process eventually trip AppKit's constraint
    /// watchdog, so the screen that would come last gets a run of its own instead.
    private static func captureHistory(model: AppModel, directory: URL, appearance: String) async {
        model.settings.settings.hasCompletedOnboarding = true
        model.startScan(kind: .home)
        await waitForScan(model)
        for candidate in model.suggestions.allCandidates where ["com.apple.Safari", "node_modules"].contains(candidate.name) {
            model.addToReview(candidate)
        }
        model.cleanup.isConfirmed = true
        await model.cleanup.execute()
        await settle(1.0)
        // Hosted on its own: inside the split view this screen currently aborts the app (see the audit).
        await captureHosted("a13-history", in: directory, appearance: appearance, width: 900, height: 700, title: "History") {
            HistoryView().environment(model)
        }
    }

    /// Screenshots of the invented showcase Mac, for the README, the website and announcements. Run with
    /// `-OriginLensFixture showcase` (scripts/screenshots.sh does); with `-OriginLensExpandDisclosures` it takes only
    /// the shot with the sources open. Every shot is written twice: as the window alone, and with the window's
    /// shadow on a transparent background (`-shadow`).
    private static func captureShowcase(model: AppModel, directory: URL, appearance: String) async {
        alsoWithShadow = true
        model.settings.settings.hasCompletedOnboarding = true
        model.links.supportCardDismissed = true
        makeKey(mainWindow)
        model.startScan(kind: .home)
        await waitForScan(model, timeout: 180)
        let home = model.environment.homeDirectory
        func node(_ relative: String) -> NodeID? {
            model.scan.tree?.nodeID(forPath: home.appendingPathComponent(relative).path)
        }
        func inspect(_ relative: String, name: String) async {
            guard let id = node(relative) else { return }
            model.show(id, in: .explorer)
            await settle(1.8)
            capture(name, in: directory, appearance: appearance)
        }
        if InterfaceDefaults.disclosuresStartOpen {
            await inspect("Library/Caches/com.spotify.client", name: "s06-inspector-sources")
            await captureHosted("s06b-inspector-sources-full", in: directory, appearance: appearance, width: 440, height: 1_500, title: "") {
                NodeInspectorView().environment(model).frame(width: 440)
            }
            return
        }
        model.section = .overview
        await settle(1.8)
        capture("s01-overview", in: directory, appearance: appearance)

        model.showInspector = false
        model.section = .explorer
        await settle(1.8)
        capture("s02-map", in: directory, appearance: appearance)
        model.showInspector = true

        // Inside the backups folder, so the map shows both devices while the inspector explains the folder itself.
        if let backups = node("Library/Application Support/MobileSync/Backup") {
            model.section = .explorer
            model.explorer.drill(into: backups, tree: model.scan.tree, sizeMode: model.settings.settings.sizeMode, revision: model.scan.treeRevision)
            model.inspector.load(nodeID: backups, tree: model.scan.tree, revision: model.scan.treeRevision)
            await settle(1.8)
            capture("s03-inspector-iphone-backup", in: directory, appearance: appearance)
        }
        await inspect("Library/Developer/Xcode/DerivedData", name: "s08-inspector-derived-data")
        // Last, so the Spotify cache is also what the inspector shows next to the suggestions.
        await inspect("Library/Caches/com.spotify.client", name: "s04-inspector-spotify-cache")

        model.section = .suggestions
        await settle(1.8)
        capture("s05-suggestions", in: directory, appearance: appearance)

        let wanted = ["Library/Caches/Homebrew", "Library/Caches/Yarn", ".npm/_cacache", "Library/Caches/pip", "Library/Developer/Xcode/iOS DeviceSupport"]
            .map { home.appendingPathComponent($0).path }
        for candidate in model.suggestions.allCandidates where wanted.contains(candidate.url.path) {
            model.addToReview(candidate)
        }
        model.section = .review
        // Long enough for the "Added to the review" banner to go away.
        await settle(4)
        capture("s07-review", in: directory, appearance: appearance)

        // In a window of its own: one window driven through many sections trips the macOS 26+ constraint loop.
        model.showInspector = false
        await model.uninstall.loadApplications()
        if let lumora = model.uninstall.applications.first(where: { $0.bundleIdentifier == "com.lumora.Lumora" }) {
            await model.uninstall.select(lumora)
        }
        await captureRoot("s10-uninstall", section: .uninstall, model: model, directory: directory, appearance: appearance)
    }

    /// The first-launch screen: both choices, each Full Disk Access state, and the access sheet for the whole disk.
    private static func captureOnboarding(model: AppModel, directory: URL, appearance: String) async {
        model.settings.settings.hasCompletedOnboarding = false
        model.firstScanChoice = .home
        model.permissions.showForSnapshots(fullDiskAccess: .notDetermined)
        await settle(1.5)
        capture("d01-onboarding-home", in: directory, appearance: appearance)
        model.firstScanChoice = .startupDisk
        model.permissions.showForSnapshots(fullDiskAccess: .denied)
        await settle(0.8)
        capture("d02-onboarding-disk-access-off", in: directory, appearance: appearance)
        model.permissions.showForSnapshots(fullDiskAccess: .granted)
        await settle(0.8)
        capture("d03-onboarding-disk-access-on", in: directory, appearance: appearance)
        let disk = model.settings.scope(kind: .startupDisk, rootURL: URL(fileURLWithPath: "/"))
        await captureHosted("d04-access-request-disk", in: directory, appearance: appearance, width: 520, height: 330, title: "") {
            AccessExplanationSheet(request: AccessRequest(scope: disk)).environment(model)
        }
    }

    /// Renders the whole app window — sidebar, toolbar, inspector — for one section.
    private static func captureRoot(
        _ name: String,
        section: AppSection,
        model: AppModel,
        directory: URL,
        appearance: String,
        width: CGFloat = 1_280,
        height: CGFloat = 820
    ) async {
        model.section = section
        let window = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
        )
        let hosting = NSHostingView(rootView: RootView().environment(model))
        hosting.sceneBridgingOptions = [.toolbars, .title]
        window.title = "OriginLens"
        window.toolbarStyle = .unified
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        makeKey(window)
        await settle(2.5)
        capture(name, in: directory, appearance: appearance, window: window)
        window.orderOut(nil)
        await settle(0.4)
    }

    // MARK: Helpers

    private static func settle(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private static func waitForScan(_ model: AppModel, timeout: Double = 30) async {
        for _ in 0..<Int(timeout * 10) where model.scan.phase != .finished || model.suggestions.isComputing {
            await settle(0.1)
        }
        await settle(1.0)
    }

    /// Renders one view in its own window — the way to photograph a sheet or a settings tab without
    /// pretending to click through the interface.
    private static func captureHosted<Content: View>(
        _ name: String,
        in directory: URL,
        appearance: String,
        width: CGFloat,
        height: CGFloat,
        title: String,
        @ViewBuilder content: () -> Content
    ) async {
        let window = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: width, height: height),
            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.title = title
        window.contentView = NSHostingView(rootView: content())
        window.isReleasedWhenClosed = false
        makeKey(window)
        await settle(2.0)
        capture(name, in: directory, appearance: appearance, window: window)
        window.orderOut(nil)
        makeKey(mainWindow)
        await settle(0.4)
    }

    /// Set by the showcase: every shot is also written with the window's shadow, for pages without a frame of their own.
    private static var alsoWithShadow = false

    /// A window that is not the key window is drawn inactive: grey traffic lights, faded sidebar and toolbar.
    private static func makeKey(_ window: NSWindow?) {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private static func capture(_ name: String, in directory: URL, appearance: String, window explicit: NSWindow? = nil) {
        guard let window = explicit ?? mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        // The composited window, as the window server draws it: SwiftUI and glass layers are not drawn by
        // cacheDisplay. kCGWindowImageBestResolution, plus kCGWindowImageBoundsIgnoreFraming unless the shadow
        // is wanted.
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            let create = unsafeBitCast(symbol, to: CreateImage.self)
            var written = false
            for shadow in alsoWithShadow ? [false, true] : [false] {
                let options: UInt32 = shadow ? 1 << 3 : (1 << 0) | (1 << 3)
                guard let image = create(.null, 1 << 3, UInt32(window.windowNumber), options)?.takeRetainedValue() else { continue }
                let url = directory.appendingPathComponent(shadow ? "\(name)-shadow-\(appearance).png" : "\(name)-\(appearance).png")
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                written = true
            }
            if written { return }
        }
        let view = content.superview ?? content
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: representation)
        try? representation.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name)-\(appearance).png"))
    }
}
#endif
