import AppKit
import Observation
import OriginLensCore
import OriginLensScanner

/// Folder access and the optional Full Disk Access permission.
@MainActor
@Observable
final class PermissionsController {
    private let manager: PermissionManager
    private let workspace: any WorkspaceActions
    private(set) var state: PermissionState
    /// Access kept open for the folder whose results are loaded (needed for cleanup and inspection).
    private var activeAccess: SecurityScopedAccess?
    private(set) var activeAccessPath: String?

    init(manager: PermissionManager, workspace: any WorkspaceActions) {
        self.manager = manager
        self.workspace = workspace
        state = PermissionState(isSandboxed: manager.isSandboxed)
    }

    var isSandboxed: Bool { manager.isSandboxed }

    func refresh() {
        let manager = manager
        Task.detached(priority: .utility) {
            let state = manager.permissionState()
            await MainActor.run { self.state = state }
        }
    }

    func needsUserSelection(for url: URL) -> Bool {
        manager.access(for: url) == .needsUserSelection
    }

    /// Shows the open panel pre-pointed at `url`. Returns the folder the user granted, if any. `name` is what the
    /// user sees for the folder in Finder — for `/`, the startup disk's name rather than a slash.
    func requestAccess(to url: URL, named name: String? = nil) -> URL? {
        let name = name ?? url.lastPathComponent
        let message = String(localized: "macOS asks you to confirm which folders OriginLens may read. Select “\(name)” and click Grant Access. Only names, sizes and dates are read.")
        guard let selected = FolderPicker.chooseFolder(startingAt: url, message: message, prompt: String(localized: "Grant Access")) else {
            return nil
        }
        do {
            try manager.rememberAccess(to: selected)
        } catch {
            OriginLensLog.permissions.error("Bookmark failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
        return selected
    }

    /// Starts (or keeps) security-scoped access for `url`.
    func activateAccess(for url: URL) throws {
        let path = PathUtilities.standardized(url.path)
        if let activeAccessPath, PathUtilities.isPath(path, inside: activeAccessPath) { return }
        activeAccess?.end()
        activeAccess = try manager.beginAccess(to: url)
        activeAccessPath = path
    }

    func revoke(path: String) {
        manager.revokeAccess(toPath: path)
        if activeAccessPath == path {
            activeAccess?.end()
            activeAccess = nil
            activeAccessPath = nil
        }
        refresh()
    }

    func openFullDiskAccessSettings() {
        workspace.open(FullDiskAccessProbe.settingsURL)
    }

    #if DEBUG
    /// Snapshot runs show each Full Disk Access state without touching System Settings.
    func showForSnapshots(fullDiskAccess: PermissionStatus) {
        state.fullDiskAccess = fullDiskAccess
    }
    #endif
}
