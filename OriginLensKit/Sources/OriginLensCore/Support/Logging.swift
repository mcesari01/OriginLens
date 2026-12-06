import Foundation
import os

/// Central `OSLog` loggers.
///
/// Security decision: full paths can reveal personal information (client names, medical folders, ...).
/// Loggers must only be given paths through `OriginLensLog.describe(_:)`, which redacts everything
/// except the first well-known components unless the user explicitly enabled diagnostic path logging.
public enum OriginLensLog {
    public static let subsystem = "com.originlens.OriginLens"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let scanner = Logger(subsystem: subsystem, category: "scanner")
    public static let classification = Logger(subsystem: subsystem, category: "classification")
    public static let persistence = Logger(subsystem: subsystem, category: "persistence")
    public static let cleanup = Logger(subsystem: subsystem, category: "cleanup")
    public static let duplicates = Logger(subsystem: subsystem, category: "duplicates")
    public static let permissions = Logger(subsystem: subsystem, category: "permissions")

    private static let pathLoggingFlag = OSAllocatedUnfairLock(initialState: false)

    /// When `false` (default) paths are redacted before they reach the unified log.
    public static var diagnosticPathLoggingEnabled: Bool {
        get { pathLoggingFlag.withLock { $0 } }
        set { pathLoggingFlag.withLock { $0 = newValue } }
    }

    /// Returns a log-safe description of a path.
    public static func describe(_ path: String, homeDirectory: String = SystemPaths.realHomeDirectory.path) -> String {
        if diagnosticPathLoggingEnabled { return path }
        return redact(path, homeDirectory: homeDirectory)
    }

    public static func describe(_ url: URL) -> String {
        describe(url.path)
    }

    /// Keeps at most two leading components (relative to the home folder when applicable) and
    /// replaces the rest with a component count, e.g. `~/Library/Caches/…(+3)`.
    public static func redact(_ path: String, homeDirectory: String) -> String {
        let home = PathUtilities.standardized(homeDirectory)
        let standardized = PathUtilities.standardized(path)
        var prefix = ""
        var remainder = standardized
        if PathUtilities.isPath(standardized, inside: home) {
            prefix = "~"
            remainder = String(standardized.dropFirst(home.count))
        }
        let components = remainder.split(separator: "/", omittingEmptySubsequences: true)
        let kept = components.prefix(2).joined(separator: "/")
        let hidden = components.count - min(components.count, 2)
        var result = prefix.isEmpty ? "/" + kept : (kept.isEmpty ? "~" : "~/" + kept)
        if hidden > 0 { result += "/…(+\(hidden))" }
        return result
    }
}
