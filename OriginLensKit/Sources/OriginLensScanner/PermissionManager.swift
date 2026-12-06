import Darwin
import Foundation
import OriginLensCore

/// Whether OriginLens may read a folder right now.
public enum FolderAccess: Sendable, Equatable {
    /// Not sandboxed: normal file-system permissions apply.
    case unrestricted
    /// Sandboxed, and the user granted access to this folder or an enclosing folder.
    case granted(bookmarkPath: String)
    /// Sandboxed, and the user has to choose the folder in an open panel first.
    case needsUserSelection
}

/// An active security-scoped access. Call `end()` when done (also ends on deinit).
public final class SecurityScopedAccess: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    private var active: Bool

    init(url: URL, started: Bool) {
        self.url = url
        self.active = started
    }

    public func end() {
        lock.lock()
        defer { lock.unlock() }
        if active {
            url.stopAccessingSecurityScopedResource()
            active = false
        }
    }

    deinit {
        if active { url.stopAccessingSecurityScopedResource() }
    }
}

public enum PermissionError: Error, LocalizedError, Equatable {
    case accessNotGranted(String)
    case bookmarkFailed(String)

    public var errorDescription: String? {
        switch self {
        case .accessNotGranted(let path):
            L10n.format("permission.notGranted", "OriginLens does not have access to “%@”. Choose the folder to grant access.", (path as NSString).lastPathComponent)
        case .bookmarkFailed(let reason):
            L10n.format("permission.bookmarkFailed", "Access could not be remembered: %@", reason)
        }
    }
}

/// Central place for folder access and the optional Full Disk Access permission.
///
/// Security decisions:
/// - access is requested only when the user starts an action that needs it, after explaining why;
/// - grants are stored as app-scoped, security-scoped bookmarks in the app's own preferences;
/// - Full Disk Access is never required. OriginLens only *detects* it by attempting to list folders macOS
///   protects, and explains how to grant it.
public final class PermissionManager: @unchecked Sendable {
    public let store: any BookmarkStore
    public let isSandboxed: Bool
    public let homeDirectory: URL

    public init(store: any BookmarkStore, isSandboxed: Bool = SystemPaths.isSandboxed, homeDirectory: URL = SystemPaths.realHomeDirectory) {
        self.store = store
        self.isSandboxed = isSandboxed
        self.homeDirectory = homeDirectory
    }

    public func access(for url: URL) -> FolderAccess {
        guard isSandboxed else { return .unrestricted }
        let path = PathUtilities.standardized(url.path)
        let covering = store.bookmarkedPaths()
            .filter { PathUtilities.isPath(path, inside: $0) }
            .max { $0.count < $1.count }
        return covering.map { .granted(bookmarkPath: $0) } ?? .needsUserSelection
    }

    /// Remembers access to a folder the user just selected in an open panel.
    public func rememberAccess(to url: URL) throws {
        do {
            let data = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            store.saveBookmarkData(data, forPath: PathUtilities.standardized(url.path))
        } catch {
            throw PermissionError.bookmarkFailed(error.localizedDescription)
        }
    }

    public func revokeAccess(toPath path: String) {
        store.removeBookmark(forPath: path)
    }

    /// Starts security-scoped access covering `url`. Unsandboxed builds get a no-op token.
    public func beginAccess(to url: URL) throws -> SecurityScopedAccess {
        switch access(for: url) {
        case .unrestricted:
            return SecurityScopedAccess(url: url, started: false)
        case .needsUserSelection:
            throw PermissionError.accessNotGranted(url.path)
        case .granted(let bookmarkPath):
            guard let data = store.bookmarkData(forPath: bookmarkPath) else { throw PermissionError.accessNotGranted(url.path) }
            var isStale = false
            let resolved: URL
            do {
                resolved = try URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
            } catch {
                store.removeBookmark(forPath: bookmarkPath)
                throw PermissionError.accessNotGranted(url.path)
            }
            let started = resolved.startAccessingSecurityScopedResource()
            if isStale, let refreshed = try? resolved.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                store.saveBookmarkData(refreshed, forPath: bookmarkPath)
            }
            return SecurityScopedAccess(url: resolved, started: started)
        }
    }

    public func permissionState() -> PermissionState {
        PermissionState(fullDiskAccess: fullDiskAccessStatus(), bookmarkedFolders: store.bookmarkedPaths(), isSandboxed: isSandboxed)
    }

    /// Inside the sandbox the protected folders can only be tried through a folder the user granted: without one,
    /// the refusal comes from the sandbox and says nothing about Full Disk Access.
    private func fullDiskAccessStatus() -> PermissionStatus {
        guard isSandboxed else { return FullDiskAccessProbe.status(homeDirectory: homeDirectory) }
        guard let access = try? beginAccess(to: homeDirectory) else { return .notDetermined }
        defer { access.end() }
        return FullDiskAccessProbe.status(homeDirectory: homeDirectory)
    }
}

/// Detects Full Disk Access without reading any content.
public enum FullDiskAccessProbe {
    /// Folders macOS protects with privacy controls. Listing (not reading) them reveals whether access was granted.
    static let protectedFolders = ["Library/Safari", "Library/Mail", "Library/Messages", "Library/Application Support/com.apple.TCC"]

    public static func status(homeDirectory: URL) -> PermissionStatus {
        var sawDenied = false
        for relative in protectedFolders {
            let path = homeDirectory.appendingPathComponent(relative).path
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
            let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if descriptor >= 0 {
                close(descriptor)
                return .granted
            }
            if errno == EPERM || errno == EACCES { sawDenied = true }
        }
        return sawDenied ? .denied : .notDetermined
    }

    /// Deep link to System Settings › Privacy & Security › Full Disk Access.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}
