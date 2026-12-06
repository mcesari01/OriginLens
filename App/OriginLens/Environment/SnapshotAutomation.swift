#if DEBUG
import AppKit
import OriginLensCore
import SwiftUI

/// Debug-only: renders the main window to PNG files for visual review and documentation screenshots.
///
/// Runs only with `-OriginLensUITestMode -OriginLensSnapshotDirectory <path>` in a Debug build. The app renders
/// its own window (no screen-recording permission involved) and quits when done.
@MainActor
enum SnapshotAutomation {
    static var directory: URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-OriginLensSnapshotDirectory"), arguments.indices.contains(index + 1) else { return nil }
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    static func trace(_ message: String, in directory: URL) {
        let url = directory.appendingPathComponent("trace.log")
        let line = "\(Date()) \(message)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    private static var started = false
    private static var hostingWindow: NSWindow?

    /// Background launches may not open a SwiftUI window, so snapshot runs host the root view themselves.
    static func openWindowIfRequested(model: AppModel) {
        guard model.environment.options.isUITestMode, directory != nil else { return }
        let hosting = NSHostingView(rootView: RootView().environment(model))
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(
            contentRect: NSRect(x: 60, y: 60, width: 1_280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "OriginLens"
        window.toolbarStyle = .unified
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        // Key, so it is photographed as the active window rather than with grey traffic lights and faded controls.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        hostingWindow = window
    }

    static func runIfRequested(model: AppModel) {
        guard model.environment.options.isUITestMode, let directory, !started else { return }
        if AuditSnapshots.isRequested {
            let appearance = ProcessInfo.processInfo.arguments.contains("-OriginLensSnapshotDark") ? "dark" : "light"
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
            AuditSnapshots.run(model: model, directory: directory, appearance: appearance)
            return
        }
        started = true
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            trace("started; windows=\(NSApp.windows.map { "\($0.className) visible=\($0.isVisible) main=\($0.canBecomeMain)" })", in: directory)
            let appearance = ProcessInfo.processInfo.arguments.contains("-OriginLensSnapshotDark") ? "dark" : "light"
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
            try? await Task.sleep(for: .seconds(1.5))
            if !model.settings.settings.hasCompletedOnboarding {
                capture("01-onboarding", in: directory, appearance: appearance)
                model.settings.settings.hasCompletedOnboarding = true
                try? await Task.sleep(for: .seconds(1))
            }
            model.startScan(kind: .home)
            for _ in 0..<200 where model.scan.phase != .finished || model.suggestions.isComputing {
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .seconds(1))
            model.section = .overview
            try? await Task.sleep(for: .seconds(1))
            capture("02-overview", in: directory, appearance: appearance)

            model.section = .explorer
            try? await Task.sleep(for: .seconds(1))
            capture("03-explorer-map", in: directory, appearance: appearance)
            if let tree = model.scan.tree, let library = tree.nodeID(forPath: model.environment.homeDirectory.appendingPathComponent("Library").path) {
                model.explorer.drill(into: library, tree: tree, sizeMode: .allocated, revision: model.scan.treeRevision)
                if let caches = tree.nodeID(forPath: model.environment.homeDirectory.appendingPathComponent("Library/Caches").path) {
                    model.select(caches)
                }
                try? await Task.sleep(for: .seconds(1.5))
                capture("04-explorer-inspector", in: directory, appearance: appearance)
                if let safari = tree.nodeID(forPath: model.environment.homeDirectory.appendingPathComponent("Library/Caches/com.apple.Safari").path) {
                    model.show(safari)
                    try? await Task.sleep(for: .seconds(1.5))
                    capture("05-inspector-safari", in: directory, appearance: appearance)
                }
            }
            model.explorer.mode = .list
            try? await Task.sleep(for: .seconds(1))
            capture("06-explorer-list", in: directory, appearance: appearance)
            model.explorer.mode = .map

            model.section = .suggestions
            try? await Task.sleep(for: .seconds(1.5))
            capture("07-suggestions", in: directory, appearance: appearance)

            for candidate in model.suggestions.allCandidates where ["com.apple.Safari", "node_modules", "ExampleInstaller.dmg"].contains(candidate.name) {
                model.addToReview(candidate)
            }
            model.section = .review
            // Let the "Added to review" banners disappear first.
            try? await Task.sleep(for: .seconds(3.5))
            capture("08-cleanup-review", in: directory, appearance: appearance)

            model.section = .diagnostics
            try? await Task.sleep(for: .seconds(1))
            capture("09-diagnostics", in: directory, appearance: appearance)

            model.section = .uninstall
            await model.uninstall.loadApplications()
            if let application = model.uninstall.applications.first(where: { $0.bundleIdentifier == "com.example.app" }) {
                await model.uninstall.select(application)
            }
            try? await Task.sleep(for: .seconds(1.5))
            capture("10-uninstall", in: directory, appearance: appearance)

            // The evidence section is taller than the inspector column, so it gets its own capture.
            if let tree = model.scan.tree {
                let derivedData = tree.nodeID(forPath: model.environment.homeDirectory.appendingPathComponent("Library/Developer/Xcode/DerivedData").path)
                let safari = tree.nodeID(forPath: model.environment.homeDirectory.appendingPathComponent("Library/Caches/com.apple.Safari").path)
                if let node = derivedData ?? safari {
                    model.section = .explorer
                    model.show(node)
                    try? await Task.sleep(for: .seconds(2))
                    await captureInspector("11-knowledge-inspector", model: model, in: directory, appearance: appearance)
                }
            }
            NSApp.terminate(nil)
        }
    }

    /// Renders the inspector on its own, tall enough to show the whole evidence section.
    static func captureInspector(_ name: String, model: AppModel, in directory: URL, appearance: String) async {
        let hosting = NSHostingView(rootView: NodeInspectorView().environment(model).frame(width: 420))
        let window = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: 420, height: 1_500),
            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.title = "Why does OriginLens think this?"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        let previous = hostingWindow
        hostingWindow = window
        try? await Task.sleep(for: .seconds(2))
        capture(name, in: directory, appearance: appearance)
        window.orderOut(nil)
        hostingWindow = previous
    }

    static func capture(_ name: String, in directory: URL, appearance: String) {
        guard let window = hostingWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let content = window.contentView else {
            trace("capture \(name): no window among \(NSApp.windows.map(\.className))", in: directory)
            return
        }
        trace("capture \(name): \(window.frame)", in: directory)
        content.layoutSubtreeIfNeeded()
        let url = directory.appendingPathComponent("\(name)-\(appearance).png")
        // Capture the composited window (SwiftUI and glass layers are not drawn by cacheDisplay).
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            let create = unsafeBitCast(symbol, to: CreateImage.self)
            // kCGWindowListOptionIncludingWindow, kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution
            if let image = create(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue() {
                let representation = NSBitmapImageRep(cgImage: image)
                try? representation.representation(using: .png, properties: [:])?.write(to: url)
                trace("captured \(name) via window server \(image.width)x\(image.height)", in: directory)
                return
            }
            trace("window server capture unavailable for \(name)", in: directory)
        }
        let view = content.superview ?? content
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: representation)
        try? representation.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
