import Foundation

/// Distribution settings injected at build time (see `Config/OriginLens.xcconfig` and `Info.plist`).
///
/// OriginLens is free: nothing in this configuration gates functionality. `supportURL` is an optional,
/// external link that only ever opens in the user's browser.
public struct ReleaseConfiguration: Codable, Sendable, Hashable {
    public var productName: String
    public var version: String
    public var build: String
    public var bundleIdentifier: String
    public var supportURL: URL?
    public var websiteURL: URL?
    public var privacyURL: URL?
    public var releaseNotesURL: URL?
    public var downloadURL: URL?
    public var contactURL: URL?
    /// Public keys that may sign knowledge packs, as `identifier:base64` descriptors.
    /// Empty (the default) means this build installs no packs at all.
    public var knowledgePackKeys: [String]

    public init(
        productName: String = "OriginLens",
        version: String = "0.1.0",
        build: String = "1",
        bundleIdentifier: String = "com.example.OriginLens",
        supportURL: URL? = nil,
        websiteURL: URL? = nil,
        privacyURL: URL? = nil,
        releaseNotesURL: URL? = nil,
        downloadURL: URL? = nil,
        contactURL: URL? = nil,
        knowledgePackKeys: [String] = []
    ) {
        self.productName = productName
        self.version = version
        self.build = build
        self.bundleIdentifier = bundleIdentifier
        self.supportURL = supportURL
        self.websiteURL = websiteURL
        self.privacyURL = privacyURL
        self.releaseNotesURL = releaseNotesURL
        self.downloadURL = downloadURL
        self.contactURL = contactURL
        self.knowledgePackKeys = knowledgePackKeys
    }

    /// Info.plist keys. Values are filled from build settings such as `ORIGINLENS_SUPPORT_URL`.
    public enum InfoKey {
        public static let supportURL = "OriginLensSupportURL"
        public static let websiteURL = "OriginLensWebsiteURL"
        public static let privacyURL = "OriginLensPrivacyURL"
        public static let releaseNotesURL = "OriginLensReleaseNotesURL"
        public static let downloadURL = "OriginLensDownloadURL"
        public static let contactURL = "OriginLensContactURL"
        public static let knowledgePackKeys = "OriginLensKnowledgeKeys"
    }

    public init(infoDictionary: [String: Any]) {
        func url(_ key: String) -> URL? {
            (infoDictionary[key] as? String).flatMap(ExternalLinkPolicy.validatedURL(from:))
        }
        self.init(
            productName: (infoDictionary["CFBundleDisplayName"] as? String) ?? (infoDictionary["CFBundleName"] as? String) ?? "OriginLens",
            version: (infoDictionary["CFBundleShortVersionString"] as? String) ?? "0.0.0",
            build: (infoDictionary["CFBundleVersion"] as? String) ?? "0",
            bundleIdentifier: (infoDictionary["CFBundleIdentifier"] as? String) ?? "com.example.OriginLens",
            supportURL: url(InfoKey.supportURL),
            websiteURL: url(InfoKey.websiteURL),
            privacyURL: url(InfoKey.privacyURL),
            releaseNotesURL: url(InfoKey.releaseNotesURL),
            downloadURL: url(InfoKey.downloadURL),
            contactURL: url(InfoKey.contactURL),
            knowledgePackKeys: (infoDictionary[InfoKey.knowledgePackKeys] as? String)?
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty } ?? []
        )
    }

    public var versionDescription: String {
        L10n.format("release.version", "Version %@ (%@)", version, build)
    }

    /// Links that are still pointing at the documentation placeholder domain.
    public var placeholderLinks: [String] {
        let links: [(String, URL?)] = [
            ("supportURL", supportURL), ("websiteURL", websiteURL), ("privacyURL", privacyURL),
            ("releaseNotesURL", releaseNotesURL), ("downloadURL", downloadURL), ("contactURL", contactURL),
        ]
        return links.compactMap { name, url in url.map(ExternalLinkPolicy.isPlaceholder) == true ? name : nil }
    }
}

/// Validation for links that leave the app.
///
/// Security decision: only `https` URLs with a host are accepted, so a mis-configured build can never
/// turn the support link into a `file:`, `javascript:` or custom-scheme launcher.
public enum ExternalLinkPolicy {
    /// Hosts that mean "not configured yet". `.invalid` is reserved by RFC 2606 and can never resolve, so a
    /// build that still points at it is unmistakably unfinished rather than quietly wrong.
    public static let placeholderHosts: Set<String> = ["example.com", "www.example.com"]

    public static func validatedURL(from string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$("), let components = URLComponents(string: trimmed) else { return nil }
        guard components.scheme?.lowercased() == "https", let host = components.host, !host.isEmpty else { return nil }
        guard components.user == nil, components.password == nil else { return nil }
        return components.url
    }

    public static func isAllowed(_ url: URL) -> Bool {
        validatedURL(from: url.absoluteString) != nil
    }

    public static func isPlaceholder(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        if host == "invalid" || host.hasSuffix(".invalid") { return true }
        return placeholderHosts.contains(host) || host.hasSuffix(".example.com")
    }
}

/// Copy for the optional support card. Wording is deliberately not "buy", "purchase", "subscribe" or "license".
public enum SupportCopy {
    public static var title: String { L10n.string("support.title", "Support development") }
    public static var message: String {
        L10n.string(
            "support.message",
            "OriginLens is free and has no locked features. If it helped you understand or clean up your Mac, you can optionally support its development."
        )
    }
    public static var shortMessage: String {
        L10n.string("support.short", "OriginLens is free and has no locked features. If it helped you, you can optionally support development.")
    }
    public static var footnote: String {
        L10n.string("support.footnote", "Opens in your browser. Support is optional and does not unlock anything.")
    }
    public static var notConfigured: String {
        L10n.string("support.notConfigured", "A support link has not been configured for this build.")
    }
}
