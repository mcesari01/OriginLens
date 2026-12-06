import AppKit
import Observation
import OriginLensCore
import OriginLensScanner

/// Observable wrapper around persisted user settings.
@MainActor
@Observable
final class SettingsStore {
    private let repository: any SettingsRepository

    var settings: UserSettings {
        didSet {
            guard settings != oldValue else { return }
            repository.save(settings)
            OriginLensLog.diagnosticPathLoggingEnabled = settings.diagnosticPathLogging
        }
    }

    init(repository: any SettingsRepository) {
        self.repository = repository
        settings = repository.load()
        OriginLensLog.diagnosticPathLoggingEnabled = settings.diagnosticPathLogging
    }

    func addExclusion(_ path: String) {
        let standardized = PathUtilities.standardized(path)
        guard !settings.exclusions.contains(where: { $0.caseInsensitiveCompare(standardized) == .orderedSame }) else { return }
        settings.exclusions.append(standardized)
    }

    func removeExclusion(_ path: String) {
        settings.exclusions.removeAll { $0 == path }
    }

    func scope(kind: ScanScopeKind, rootURL: URL, displayName: String? = nil) -> ScanScope {
        ScanScope(
            kind: kind,
            rootURL: rootURL,
            displayName: displayName,
            crossesVolumes: settings.crossVolumes,
            includesAppContainers: settings.includeAppContainers,
            exclusions: settings.exclusions,
            retentionThreshold: settings.retentionThreshold
        )
    }
}

/// Opens the optional support link and the landing-page links.
///
/// The support action is technically separate from scanning and cleanup: it only validates and opens a URL.
/// It never gates features, never blocks, and is not offered before the first scan has completed.
@MainActor
@Observable
final class LinkController {
    enum Destination: String, CaseIterable, Identifiable {
        case support
        case website
        case privacy
        case releaseNotes
        case download
        case contact

        var id: String { rawValue }

        var title: String {
            switch self {
            case .support: SupportCopy.title
            case .website: String(localized: "Website")
            case .privacy: String(localized: "Privacy Policy")
            case .releaseNotes: String(localized: "Release Notes")
            case .download: String(localized: "Download Latest Version")
            case .contact: String(localized: "Contact & Help")
            }
        }

        var symbolName: String {
            switch self {
            case .support: "heart"
            case .website: "globe"
            case .privacy: "hand.raised"
            case .releaseNotes: "doc.text"
            case .download: "arrow.down.circle"
            case .contact: "questionmark.bubble"
            }
        }
    }

    let configuration: ReleaseConfiguration
    private let workspace: any WorkspaceActions
    private(set) var lastOpenedURL: URL?
    /// The user dismissed the post-scan support card for this session.
    var supportCardDismissed = false

    init(configuration: ReleaseConfiguration, workspace: any WorkspaceActions) {
        self.configuration = configuration
        self.workspace = workspace
    }

    func url(for destination: Destination) -> URL? {
        switch destination {
        case .support: configuration.supportURL
        case .website: configuration.websiteURL
        case .privacy: configuration.privacyURL
        case .releaseNotes: configuration.releaseNotesURL
        case .download: configuration.downloadURL
        case .contact: configuration.contactURL
        }
    }

    func isAvailable(_ destination: Destination) -> Bool {
        url(for: destination) != nil
    }

    /// Opens the destination in the default browser. Only validated `https` links are opened.
    @discardableResult
    func open(_ destination: Destination) -> Bool {
        guard let url = url(for: destination), ExternalLinkPolicy.isAllowed(url) else { return false }
        return openExternal(url)
    }

    /// Opens any external link the user asked for — a knowledge source, or a community search they
    /// confirmed. The same `https`-only policy applies, and nothing is opened on its own.
    @discardableResult
    func openExternal(_ url: URL) -> Bool {
        guard ExternalLinkPolicy.isAllowed(url) else { return false }
        lastOpenedURL = url
        return workspace.open(url)
    }
}

/// Transient, non-blocking confirmations ("Added to review"). Also announced to VoiceOver.
@MainActor
@Observable
final class BannerCenter {
    struct Banner: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let symbolName: String
    }

    private(set) var current: Banner?

    func show(_ message: String, symbolName: String = "checkmark.circle") {
        let banner = Banner(message: message, symbolName: symbolName)
        current = banner
        Announcer.announce(message)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.current?.id == banner.id { self?.current = nil }
        }
    }
}

enum Announcer {
    @MainActor
    static func announce(_ message: String) {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first else { return }
        NSAccessibility.post(
            element: window,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }
}
