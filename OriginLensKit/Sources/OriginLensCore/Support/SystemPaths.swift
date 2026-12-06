import Foundation

public enum SystemPaths {
    /// The user's real home folder.
    ///
    /// Inside the App Sandbox `NSHomeDirectory()` returns the app's container, so the account database is
    /// consulted instead. Scans still require the user to grant access to this folder.
    public static let realHomeDirectory: URL = {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: directory), isDirectory: true).standardizedFileURL
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL
    }()

    /// `true` when running inside the App Sandbox.
    public static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    /// The user's Trash on the startup volume.
    public static var userTrash: URL {
        realHomeDirectory.appendingPathComponent(".Trash", isDirectory: true)
    }
}
