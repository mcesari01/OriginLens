import Darwin
import Foundation
import OriginLensClassification
import OriginLensCore

/// Builds synthetic file trees in a temporary directory.
///
/// Fixtures never touch the real home folder: every path is created below a unique folder in the temporary
/// directory, and `remove()` refuses to operate on anything else.
public final class FixtureBuilder: @unchecked Sendable {
    public let root: URL
    private var lockedPaths: [String] = []

    public init(name: String = "Fixture", baseDirectory: URL? = nil) throws {
        let base = baseDirectory ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        // Resolve /var → /private/var so paths match what the file system reports.
        let resolvedBase = URL(fileURLWithPath: (base.path as NSString).resolvingSymlinksInPath, isDirectory: true)
        root = resolvedBase.appendingPathComponent("OriginLensFixture-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        remove()
    }

    public func url(_ relativePath: String) -> URL {
        relativePath.isEmpty ? root : root.appendingPathComponent(relativePath)
    }

    public func path(_ relativePath: String) -> String {
        url(relativePath).path
    }

    @discardableResult
    public func directory(_ relativePath: String, modified: Date? = nil) throws -> URL {
        let url = url(relativePath)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if let modified { try setModificationDate(modified, for: relativePath) }
        return url
    }

    /// Creates a file with `size` bytes. `sparse` files report the logical size but allocate almost nothing.
    @discardableResult
    public func file(_ relativePath: String, size: Int = 0, modified: Date? = nil, sparse: Bool = false, contents: Data? = nil) throws -> URL {
        let url = url(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let contents {
            try contents.write(to: url)
        } else if sparse {
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            guard descriptor >= 0 else { throw FixtureError.posix(errno, url.path) }
            defer { close(descriptor) }
            guard ftruncate(descriptor, off_t(size)) == 0 else { throw FixtureError.posix(errno, url.path) }
        } else {
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            guard descriptor >= 0 else { throw FixtureError.posix(errno, url.path) }
            defer { close(descriptor) }
            if size > 0 {
                var remaining = size
                let chunk = [UInt8](repeating: 0x5A, count: min(size, 1 << 20))
                while remaining > 0 {
                    let count = min(remaining, chunk.count)
                    let written = chunk.withUnsafeBytes { write(descriptor, $0.baseAddress, count) }
                    guard written > 0 else { throw FixtureError.posix(errno, url.path) }
                    remaining -= written
                }
            }
        }
        if let modified { try setModificationDate(modified, for: relativePath) }
        return url
    }

    /// Creates a file with deterministic, seed-dependent contents (for duplicate detection tests).
    @discardableResult
    public func file(_ relativePath: String, pattern seed: UInt8, size: Int, modified: Date? = nil) throws -> URL {
        var bytes = [UInt8](repeating: 0, count: size)
        var value = UInt32(seed) &* 2_654_435_761
        for index in bytes.indices {
            value = value &* 1_103_515_245 &+ 12_345
            bytes[index] = UInt8(truncatingIfNeeded: value >> 16)
        }
        return try file(relativePath, modified: modified, contents: Data(bytes))
    }

    @discardableResult
    public func symbolicLink(_ relativePath: String, destination: String) throws -> URL {
        let url = url(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
        return url
    }

    @discardableResult
    public func hardLink(_ relativePath: String, to existingRelativePath: String) throws -> URL {
        let url = url(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: self.url(existingRelativePath), to: url)
        return url
    }

    public func setModificationDate(_ date: Date, for relativePath: String) throws {
        let seconds = date.timeIntervalSince1970
        let time = timespec(tv_sec: Int(seconds.rounded(.down)), tv_nsec: Int((seconds - seconds.rounded(.down)) * 1_000_000_000))
        // [access time, modification time]; the link itself is updated, never its destination.
        var times = [time, time]
        guard utimensat(AT_FDCWD, path(relativePath), &times, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw FixtureError.posix(errno, relativePath)
        }
    }

    /// Sets the modification date of every folder below `relativePath` (inclusive). Creating files updates
    /// folder dates, so fixtures call this last to make "untouched for months" scenarios realistic.
    public func setDirectoryModificationDates(under relativePath: String, to date: Date, except exceptions: Set<String> = []) throws {
        let base = url(relativePath)
        var directories = [base]
        if let enumerator = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            for case let child as URL in enumerator {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isDirectory == true && values?.isSymbolicLink != true { directories.append(child) }
            }
        }
        let exceptionPaths = Set(exceptions.map { url($0).standardizedFileURL.path })
        for directory in directories where !exceptionPaths.contains(directory.standardizedFileURL.path) {
            let relative = String(directory.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
            try setModificationDate(date, for: relative)
        }
    }

    /// Removes all permissions from a folder so listing it fails. Restored by `remove()`.
    public func makeUnreadable(_ relativePath: String) throws {
        guard chmod(path(relativePath), 0) == 0 else { throw FixtureError.posix(errno, relativePath) }
        lockedPaths.append(path(relativePath))
    }

    /// Deletes the fixture folder (test clean-up only; guarded to the temporary fixture root).
    public func remove() {
        for locked in lockedPaths {
            chmod(locked, 0o755)
        }
        lockedPaths.removeAll()
        guard root.lastPathComponent.hasPrefix("OriginLensFixture-") else { return }
        try? FileManager.default.removeItem(at: root)
    }

    /// Removes fixture folders left behind by earlier runs (for example UI-test launches that were terminated).
    /// Only folders named `OriginLensFixture-<name>-*` directly inside `baseDirectory` are touched.
    public static func removeStaleFixtures(named name: String, in baseDirectory: URL) {
        let base = URL(fileURLWithPath: (baseDirectory.path as NSString).resolvingSymlinksInPath, isDirectory: true)
        let prefix = "OriginLensFixture-\(name)-"
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return }
        for entry in entries where entry.hasPrefix(prefix) {
            let url = base.appendingPathComponent(entry)
            restorePermissions(below: url)
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Makes folders (never following symbolic links) writable again so unreadable test folders can be removed.
    static func restorePermissions(below url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
        chmod(url.path, 0o755)
        for child in (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] {
            restorePermissions(below: url.appendingPathComponent(child))
        }
    }

    public static func daysAgo(_ days: Double, from now: Date = Date()) -> Date {
        now.addingTimeInterval(-days * 86_400)
    }
}

public enum FixtureError: Error, CustomStringConvertible {
    case posix(Int32, String)

    public var description: String {
        switch self {
        case .posix(let code, let path): "\(String(cString: strerror(code))) (\(path))"
        }
    }
}

/// An `ApplicationInventory` with fixed answers.
public struct FakeApplicationInventory: ApplicationInventory {
    public var installed: [String: String]
    public var running: Set<String>
    public var versions: [String: String]

    public init(installed: [String: String] = [:], running: Set<String> = [], versions: [String: String] = [:]) {
        self.installed = Dictionary(uniqueKeysWithValues: installed.map { ($0.key.lowercased(), $0.value) })
        self.running = Set(running.map { $0.lowercased() })
        self.versions = Dictionary(uniqueKeysWithValues: versions.map { ($0.key.lowercased(), $0.value) })
    }

    public func isInstalled(bundleIdentifier: String) -> Bool { installed[bundleIdentifier.lowercased()] != nil }
    public func isRunning(bundleIdentifier: String) -> Bool { running.contains(bundleIdentifier.lowercased()) }
    public func applicationName(bundleIdentifier: String) -> String? { installed[bundleIdentifier.lowercased()] }
    public func installedApplicationNames() -> Set<String> { Set(installed.values) }
    public func applicationVersion(bundleIdentifier: String) -> String? { versions[bundleIdentifier.lowercased()] }
}
