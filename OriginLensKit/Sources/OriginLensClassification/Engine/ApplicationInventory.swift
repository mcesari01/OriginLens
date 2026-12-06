import Foundation

/// Answers questions about installed and running applications. Implemented with LaunchServices and
/// NSWorkspace in the scanner module; faked in tests.
public protocol ApplicationInventory: Sendable {
    func isInstalled(bundleIdentifier: String) -> Bool
    func isRunning(bundleIdentifier: String) -> Bool
    func applicationName(bundleIdentifier: String) -> String?
    /// Display names (without `.app`) of applications in the standard application folders.
    func installedApplicationNames() -> Set<String>
    /// Short version string ("3.2.1") of an installed application, when it can be read.
    /// Used by the knowledge layer to tell whether an entry was verified for the installed version.
    func applicationVersion(bundleIdentifier: String) -> String?
}

extension ApplicationInventory {
    public func applicationVersion(bundleIdentifier: String) -> String? { nil }
}

/// Inventory that knows nothing. Stage 2 then skips app-based evidence rather than guessing.
public struct UnavailableApplicationInventory: ApplicationInventory {
    public init() {}
    public func isInstalled(bundleIdentifier: String) -> Bool { false }
    public func isRunning(bundleIdentifier: String) -> Bool { false }
    public func applicationName(bundleIdentifier: String) -> String? { nil }
    public func installedApplicationNames() -> Set<String> { [] }
}

/// Friendly names for common cache and support folder names.
public enum KnownOrigins {
    static let names: [String: String] = [
        "com.apple.safari": "Safari",
        "com.apple.safaritechnologypreview": "Safari Technology Preview",
        "com.apple.dt.xcode": "Xcode",
        "com.apple.music": "Music",
        "com.apple.tv": "TV",
        "com.apple.podcasts": "Podcasts",
        "com.apple.mail": "Mail",
        "com.apple.appstore": "App Store",
        "com.apple.bird": "iCloud Drive",
        "cloudkit": "iCloud",
        "com.apple.nsurlsessiond": "macOS background downloads",
        "com.apple.textunderstandingd": "macOS text analysis",
        "com.apple.python": "Python (Apple)",
        "com.google.chrome": "Google Chrome",
        "google": "Google apps",
        "org.mozilla.firefox": "Firefox",
        "firefox": "Firefox",
        "mozilla": "Firefox",
        "com.microsoft.edgemac": "Microsoft Edge",
        "microsoft edge": "Microsoft Edge",
        "bravesoftware": "Brave",
        "com.brave.browser": "Brave",
        "com.operasoftware.opera": "Opera",
        "company.thebrowser.browser": "Arc",
        "com.microsoft.vscode": "Visual Studio Code",
        "code": "Visual Studio Code",
        "cursor": "Cursor",
        "com.tinyspeck.slackmacgap": "Slack",
        "slack": "Slack",
        "com.hnc.discord": "Discord",
        "discord": "Discord",
        "us.zoom.xos": "Zoom",
        "com.spotify.client": "Spotify",
        "spotify": "Spotify",
        "com.figma.desktop": "Figma",
        "figma": "Figma",
        "notion.id": "Notion",
        "notion": "Notion",
        "com.docker.docker": "Docker Desktop",
        "jetbrains": "JetBrains IDEs",
        "homebrew": "Homebrew",
        "pip": "pip (Python)",
        "yarn": "Yarn",
        "cocoapods": "CocoaPods",
        "org.swift.swiftpm": "Swift Package Manager",
        "go-build": "Go",
        "ms-playwright": "Playwright",
        "cypress": "Cypress",
        "electron": "Electron",
        "node-gyp": "node-gyp",
        "typescript": "TypeScript",
        "pnpm": "pnpm",
        "deno": "Deno",
        "bun": "Bun",
        "com.adobe.acc.adobedesktopservice": "Adobe Creative Cloud",
        "adobe": "Adobe apps",
        "com.openai.chat": "ChatGPT",
        "com.anthropic.claudefordesktop": "Claude",
        "claude": "Claude",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.teams": "Microsoft Teams",
        "whatsapp": "WhatsApp",
        "net.whatsapp.whatsapp": "WhatsApp",
        "ru.keepcoder.telegram": "Telegram",
        "com.valvesoftware.steam": "Steam",
        "steam": "Steam",
        "com.getdropbox.dropbox": "Dropbox",
        "dropbox": "Dropbox",
        "com.google.drivefs": "Google Drive",
        "com.parallels.desktop.console": "Parallels Desktop",
        "com.utmapp.utm": "UTM",
        "com.vmware.fusion": "VMware Fusion",
    ]

    /// Translates a folder name (often a bundle identifier) into a probable owner name.
    public static func displayName(forFolderName folderName: String, inventory: (any ApplicationInventory)? = nil) -> String {
        let lower = folderName.lowercased()
        if let known = names[lower] { return known }
        if looksLikeBundleIdentifier(folderName) {
            if let inventoryName = inventory?.applicationName(bundleIdentifier: folderName) {
                return inventoryName
            }
            let last = folderName.split(separator: ".").last.map(String.init) ?? folderName
            return last.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        }
        return folderName
    }

    /// Bundle identifiers look like reverse DNS: at least three dot-separated parts, no spaces.
    public static func looksLikeBundleIdentifier(_ name: String) -> Bool {
        guard !name.contains(" ") else { return false }
        let parts = name.split(separator: ".")
        return parts.count >= 3 && parts.allSatisfy { !$0.isEmpty }
    }
}
