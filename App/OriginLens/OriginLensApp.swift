import AppKit
import OriginLensCore
import SwiftUI

@main
struct OriginLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private var model: AppModel { appDelegate.model }

    var body: some Scene {
        WindowGroup(id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1_280, height: 820)
        .commands {
            AppCommands(model: model)
        }

        Window(String(localized: "About OriginLens"), id: "about") {
            AboutView()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    #if DEBUG
    private var testWindowObserver: NSObjectProtocol?
    private var placedTestWindows: Set<Int> = []
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        SnapshotAutomation.openWindowIfRequested(model: model)
        if model.environment.options.isUITestMode {
            keepTestWindowOnThePrimaryDisplay()
        }
        #endif
    }

    #if DEBUG
    /// UI tests click wherever a control is drawn. A new window opens on the display the user was last working on,
    /// where another app's floating window — a video in picture-in-picture, say — can sit on top of it, so in UI-test
    /// mode the main window is moved once onto the display with the menu bar.
    private func keepTestWindowOnThePrimaryDisplay() {
        testWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let window = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                self?.placeOnPrimaryDisplay(window)
            }
        }
    }

    private func placeOnPrimaryDisplay(_ window: NSWindow) {
        guard window.identifier?.rawValue.hasPrefix("main") == true,
              placedTestWindows.insert(window.windowNumber).inserted,
              let display = NSScreen.screens.first else { return }
        let visible = display.visibleFrame
        var frame = window.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = visible.midX - frame.width / 2
        frame.origin.y = visible.midY - frame.height / 2
        window.setFrame(frame, display: true)
    }
    #endif
}

struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(String(localized: "About OriginLens")) {
                openWindow(id: "about")
            }
            Button(String(localized: "Check for Updates…")) {
                model.links.open(.releaseNotes)
            }
            .disabled(!model.links.isAvailable(.releaseNotes))
        }
        CommandGroup(replacing: .newItem) {
            Button(String(localized: "Scan Home Folder")) {
                model.startScan(kind: .home)
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.scan.isScanning)
            Button(String(localized: "Scan Folder or Volume…")) {
                model.chooseFolderAndScan()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(model.scan.isScanning)
            Button(String(localized: "Cancel Scan")) {
                model.scan.cancel()
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!model.scan.isScanning)
        }
        CommandMenu(String(localized: "Go")) {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) {
                    model.section = section
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
        CommandGroup(replacing: .help) {
            Button(String(localized: "Privacy Policy")) { model.links.open(.privacy) }
                .disabled(!model.links.isAvailable(.privacy))
            Button(String(localized: "Release Notes")) { model.links.open(.releaseNotes) }
                .disabled(!model.links.isAvailable(.releaseNotes))
            // Contact and support appear only once they lead somewhere: a greyed-out item is a dead end.
            if model.links.isAvailable(.contact) {
                Button(String(localized: "Contact & Help")) { model.links.open(.contact) }
            }
            if model.links.isAvailable(.support) {
                Divider()
                Button(SupportCopy.title) { model.links.open(.support) }
            }
        }
    }
}
