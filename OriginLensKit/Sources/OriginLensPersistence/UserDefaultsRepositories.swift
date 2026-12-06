import Foundation
import OriginLensCore
import os

/// Stores `UserSettings` as JSON in the app's own preferences.
public final class UserDefaultsSettingsRepository: SettingsRepository, @unchecked Sendable {
    public static let key = "OriginLens.UserSettings.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> UserSettings {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: Self.key), let settings = try? JSONDecoder().decode(UserSettings.self, from: data) else {
            return UserSettings()
        }
        return settings
    }

    public func save(_ settings: UserSettings) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// Stores security-scoped bookmarks in the app's own preferences (inside the sandbox container).
public final class UserDefaultsBookmarkStore: BookmarkStore, @unchecked Sendable {
    public static let key = "OriginLens.Bookmarks.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func all() -> [String: Data] {
        (defaults.dictionary(forKey: Self.key) as? [String: Data]) ?? [:]
    }

    public func bookmarkData(forPath path: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return all()[path]
    }

    public func saveBookmarkData(_ data: Data, forPath path: String) {
        lock.lock()
        defer { lock.unlock() }
        var bookmarks = all()
        bookmarks[path] = data
        defaults.set(bookmarks, forKey: Self.key)
    }

    public func removeBookmark(forPath path: String) {
        lock.lock()
        defer { lock.unlock() }
        var bookmarks = all()
        bookmarks[path] = nil
        defaults.set(bookmarks, forKey: Self.key)
    }

    public func bookmarkedPaths() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return all().keys.sorted()
    }
}
