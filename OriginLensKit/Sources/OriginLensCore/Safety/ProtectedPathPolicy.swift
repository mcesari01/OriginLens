import Foundation

/// Why a location is hard-protected or has a high-risk floor.
public enum ProtectionReason: String, Codable, Sendable, Hashable, CaseIterable {
    case systemLocation
    case volumeRoot
    case homeDirectory
    case structuralFolder
    case keychain
    case credentials
    case systemApplication
    case otherUsers
    case applicationSettings
    case cloudSynced
    case personalAppData
}

/// A safety floor imposed by `ProtectedPathPolicy`. Rules and providers may make a classification
/// stricter than the floor, never more permissive.
public struct ProtectionVerdict: Codable, Sendable, Hashable {
    public let floor: SafetyLevel
    public let reason: ProtectionReason
    public let category: FileCategory
    public let explanation: String

    public init(floor: SafetyLevel, reason: ProtectionReason, category: FileCategory, explanation: String) {
        self.floor = floor
        self.reason = reason
        self.category = category
        self.explanation = explanation
    }

    public var isHardProtected: Bool { floor == .protected }
}

/// Non-overridable protection rules.
///
/// Security decision: this policy is deliberately separate from the (data-driven, extensible) rule
/// catalog. It encodes the promises OriginLens makes to users — never offering system files,
/// credentials, keychains, other users' data or structural folders — and is re-checked by the
/// cleanup planner and executor immediately before any file is moved.
public struct ProtectedPathPolicy: Sendable {
    public static let defaultSystemRoots: [String] = [
        "/System", "/private", "/usr", "/bin", "/sbin", "/var", "/etc", "/tmp", "/cores", "/dev",
        "/Library", "/opt", "/Network", "/.vol", "/.fseventsd", "/.Spotlight-V100", "/.DocumentRevisions-V100",
        "/.MobileBackups", "/.PKInstallSandboxManager", "/.PKInstallSandboxManager-SystemSoftware",
    ]

    /// Folders directly inside the home folder that must never be removed themselves.
    static let structuralHomeFolders: [String] = [
        "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications", "Sites",
        "Library", "Library/Caches", "Library/Logs", "Library/Application Support", "Library/Containers",
        "Library/Group Containers", "Library/Preferences", "Library/Mobile Documents", "Library/CloudStorage",
        ".Trash", ".config", ".local", ".cache",
    ]

    static let credentialHomeFolders: [String] = [
        ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".password-store", ".docker", ".config/gcloud", ".config/gh",
        ".terraform.d", ".oci", ".vault-token",
    ]

    static let personalAppDataFolders: [String] = [
        "Library/Mail", "Library/Messages", "Library/Calendars", "Library/Application Support/AddressBook",
        "Library/Photos", "Library/Safari", "Library/Accounts", "Library/Cookies", "Library/HomeKit",
        "Library/Application Support/MobileSync", "Library/Application Support/CallHistoryDB",
        "Library/Application Support/Knowledge", "Library/Passes", "Library/Reminders", "Library/Notes",
        "Library/Group Containers/group.com.apple.notes",
    ]

    static let credentialFileNames: Set<String> = [
        "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "id_rsa.pub", "id_dsa.pub", "id_ecdsa.pub", "id_ed25519.pub",
        ".netrc", ".pgpass", ".pypirc", ".npmrc", ".git-credentials", ".env", ".env.local", ".env.production",
        ".env.development", "credentials", "credentials.json", "service-account.json", "known_hosts", "authorized_keys",
    ]

    static let credentialExtensions: Set<String> = ["pem", "p12", "pfx", "keychain", "keychain-db", "kdbx", "ppk", "jks", "keystore", "mobileprovision"]

    /// Protected application bundles that ship with macOS but live in /Applications.
    static let systemApplicationPaths: [String] = ["/Applications/Safari.app", "/Applications/Utilities"]

    public let homePath: String
    private let lowerHome: String
    private let systemRoots: [String]

    public init(homeDirectory: URL, systemRoots: [String] = ProtectedPathPolicy.defaultSystemRoots) {
        homePath = PathUtilities.standardized(homeDirectory.path)
        lowerHome = homePath.lowercased()
        self.systemRoots = systemRoots.map { $0.lowercased() }
    }

    /// Returns the protection floor for a path, or `nil` when no hard rule applies.
    public func evaluate(path rawPath: String) -> ProtectionVerdict? {
        let path = PathUtilities.standardized(rawPath)
        let lower = path.lowercased()
        let name = (path as NSString).lastPathComponent

        if lower == "/" || lower.isEmpty {
            return verdict(.protected, .volumeRoot, .systemData)
        }

        if Self.isInside(lower, lowerHome + "/library/keychains") {
            return verdict(.protected, .keychain, .userData)
        }
        // Credentials are protected wherever they are found.
        if let credential = credentialVerdict(name: name) {
            return credential
        }

        if Self.isInside(lower, lowerHome) {
            return evaluateInsideHome(lower: lower)
        }

        for root in systemRoots where Self.isInside(lower, root) {
            return verdict(.protected, .systemLocation, .systemData)
        }

        if lower == "/users" || lower == "/users/shared" || lower == "/volumes" || lower == "/applications" {
            return verdict(.protected, .structuralFolder, .systemData)
        }
        if lower.hasPrefix("/users/") && !lower.hasPrefix("/users/shared/") {
            return verdict(.protected, .otherUsers, .userData)
        }
        if lower.hasPrefix("/volumes/") && lower.dropFirst("/volumes/".count).firstIndex(of: "/") == nil {
            return verdict(.protected, .volumeRoot, .systemData)
        }
        for appPath in Self.systemApplicationPaths where Self.isInside(lower, appPath.lowercased()) {
            return verdict(.protected, .systemApplication, .applications)
        }
        return nil
    }

    /// `true` when the path may never be offered for cleanup.
    public func isHardProtected(path: String) -> Bool {
        evaluate(path: path)?.isHardProtected ?? false
    }

    private func evaluateInsideHome(lower: String) -> ProtectionVerdict? {
        if lower == lowerHome {
            return verdict(.protected, .homeDirectory, .userData)
        }
        let relative = String(lower.dropFirst(lowerHome.count + 1))

        if Self.isInside(relative, "library/keychains") {
            return verdict(.protected, .keychain, .userData)
        }
        for folder in Self.credentialHomeFolders where Self.isInside(relative, folder.lowercased()) {
            return verdict(.protected, .credentials, .userData)
        }
        for folder in Self.structuralHomeFolders where relative == folder.lowercased() {
            return verdict(.protected, .structuralFolder, Self.structuralCategory(relative))
        }
        for folder in Self.personalAppDataFolders where Self.isInside(relative, folder.lowercased()) {
            return verdict(.highRisk, .personalAppData, .userData)
        }
        if Self.isInside(relative, "library/preferences") {
            return verdict(.highRisk, .applicationSettings, .applicationSupport)
        }
        if Self.isInside(relative, "library/mobile documents") || Self.isInside(relative, "library/cloudstorage") {
            return verdict(.highRisk, .cloudSynced, .userData)
        }
        return nil
    }

    /// What a structural home folder holds, so it is labelled meaningfully (it is still protected).
    static func structuralCategory(_ relative: String) -> FileCategory {
        switch relative {
        case "library/caches", ".cache": .caches
        case "library/logs": .logs
        case "library/application support", "library/containers", "library/group containers", "library/preferences", ".config", ".local": .applicationSupport
        case "downloads": .downloads
        case "documents": .documents
        case ".trash": .trash
        case "applications": .applications
        case "library": .systemData
        default: .userData
        }
    }

    private func credentialVerdict(name: String) -> ProtectionVerdict? {
        let lowerName = name.lowercased()
        if Self.credentialFileNames.contains(lowerName) {
            return verdict(.protected, .credentials, .userData)
        }
        // Example and template files are safe to show but still not credentials.
        if lowerName.hasPrefix(".env.") && !(lowerName.hasSuffix(".example") || lowerName.hasSuffix(".sample") || lowerName.hasSuffix(".template")) {
            return verdict(.protected, .credentials, .userData)
        }
        let ext = PathUtilities.fileExtension(of: lowerName)
        if !ext.isEmpty && Self.credentialExtensions.contains(ext) {
            return verdict(.protected, .credentials, .userData)
        }
        return nil
    }

    /// Whether a file name looks like credentials. Used by the scanner to mark folders that contain them.
    public static func looksLikeCredentials(name: String) -> Bool {
        let lowerName = name.lowercased()
        if credentialFileNames.contains(lowerName) { return true }
        let ext = PathUtilities.fileExtension(of: lowerName)
        return !ext.isEmpty && credentialExtensions.contains(ext)
    }

    private static func isInside(_ lowerPath: String, _ lowerAncestor: String) -> Bool {
        if lowerPath == lowerAncestor { return true }
        guard lowerPath.hasPrefix(lowerAncestor) else { return false }
        let boundary = lowerPath.index(lowerPath.startIndex, offsetBy: lowerAncestor.count)
        return lowerPath[boundary] == "/"
    }

    private func verdict(_ floor: SafetyLevel, _ reason: ProtectionReason, _ category: FileCategory) -> ProtectionVerdict {
        ProtectionVerdict(floor: floor, reason: reason, category: category, explanation: Self.explanation(for: reason))
    }

    public static func explanation(for reason: ProtectionReason) -> String {
        switch reason {
        case .systemLocation:
            L10n.string("protection.system", "This item is inside a protected macOS system location and will not be offered for deletion.")
        case .volumeRoot:
            L10n.string("protection.volumeRoot", "This is the top level of a disk. OriginLens never offers to remove it.")
        case .homeDirectory:
            L10n.string("protection.home", "This is your home folder. OriginLens never offers to remove it.")
        case .structuralFolder:
            L10n.string("protection.structural", "This is a standard folder that macOS and apps expect to exist. The folder itself will not be offered for removal; look inside it instead.")
        case .keychain:
            L10n.string("protection.keychain", "Keychains store your passwords and certificates. OriginLens will never offer to remove them.")
        case .credentials:
            L10n.string("protection.credentials", "This looks like credentials or keys (for example SSH, cloud or signing keys). OriginLens will never offer to remove it.")
        case .systemApplication:
            L10n.string("protection.systemApp", "This app is part of macOS and is protected.")
        case .otherUsers:
            L10n.string("protection.otherUsers", "This belongs to another user account on this Mac.")
        case .applicationSettings:
            L10n.string("protection.settings", "This folder contains application settings and user data. Do not remove automatically.")
        case .cloudSynced:
            L10n.string("protection.cloud", "This is synced with a cloud service. Removing it here can remove it from all of your devices.")
        case .personalAppData:
            L10n.string("protection.personal", "This holds personal data managed by an app such as Mail, Messages, Photos or Safari. Remove data from within that app instead.")
        }
    }
}
