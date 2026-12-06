import AppKit
import OriginLensCore
import OriginLensScanner

/// Side effects that leave the app: opening links, revealing items in Finder, opening System Settings.
/// Isolated behind a protocol so UI tests can record them instead of launching other apps.
@MainActor
protocol WorkspaceActions: AnyObject {
    @discardableResult
    func open(_ url: URL) -> Bool
    func revealInFinder(_ urls: [URL])
    func openTrash(_ trashFolder: URL)
    var lastOpenedURL: URL? { get }
}

@MainActor
final class SystemWorkspaceActions: WorkspaceActions {
    private(set) var lastOpenedURL: URL?

    @discardableResult
    func open(_ url: URL) -> Bool {
        lastOpenedURL = url
        return NSWorkspace.shared.open(url)
    }

    func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func openTrash(_ trashFolder: URL) {
        if !NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: trashFolder.path) {
            NSWorkspace.shared.activateFileViewerSelecting([trashFolder])
        }
    }
}

/// Records actions instead of performing them (UI-test mode).
@MainActor
final class RecordingWorkspaceActions: WorkspaceActions {
    private(set) var lastOpenedURL: URL?
    private(set) var revealed: [URL] = []
    var onChange: (() -> Void)?

    @discardableResult
    func open(_ url: URL) -> Bool {
        lastOpenedURL = url
        onChange?()
        return true
    }

    func revealInFinder(_ urls: [URL]) {
        revealed = urls
        lastOpenedURL = urls.first
        onChange?()
    }

    func openTrash(_ trashFolder: URL) {
        lastOpenedURL = trashFolder
        onChange?()
    }
}

/// Thread-safe snapshot of running applications, kept current through NSWorkspace notifications.
final class RunningApplicationsMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var identifiers: Set<String> = []
    private var observers: [NSObjectProtocol] = []

    @MainActor
    init() {
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    @MainActor
    private func refresh() {
        let current = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        lock.lock()
        identifiers = current
        lock.unlock()
    }

    var snapshot: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return identifiers
    }
}

/// Folder selection through the system open panel. Selecting a folder is what grants the sandboxed app access.
@MainActor
enum FolderPicker {
    static func chooseFolder(startingAt directory: URL?, message: String, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = false
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = directory
        panel.message = message
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}
