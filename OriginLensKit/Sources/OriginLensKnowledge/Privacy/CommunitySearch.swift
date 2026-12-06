import Foundation
import OriginLensCore

/// Where a community search is sent. Every destination is a normal web search opened in the user's
/// browser: OriginLens itself never contacts a search engine, an API, Reddit or Stack Overflow.
public enum CommunitySearchDestination: String, Sendable, Hashable, CaseIterable, Identifiable, Codable {
    case web
    case stackOverflow
    case appleDeveloper
    case reddit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .web: L10n.string("search.destination.web", "Search the web")
        case .stackOverflow: L10n.string("search.destination.stackOverflow", "Search Stack Overflow")
        case .appleDeveloper: L10n.string("search.destination.apple", "Search Apple developer sites")
        case .reddit: L10n.string("search.destination.reddit", "Search Reddit")
        }
    }

    public var symbolName: String {
        switch self {
        case .web: "globe"
        case .stackOverflow: "chevron.left.forwardslash.chevron.right"
        case .appleDeveloper: "apple.logo"
        case .reddit: "person.2"
        }
    }

    /// Added to the query so the search stays on one site. Nothing else changes.
    var siteFilter: String? {
        switch self {
        case .web: nil
        case .stackOverflow: "site:stackoverflow.com"
        case .appleDeveloper: "site:developer.apple.com OR site:support.apple.com"
        case .reddit: "site:reddit.com"
        }
    }

    /// The single host that receives the query.
    public static let searchHost = "duckduckgo.com"
}

/// A prepared search: what would be sent, what was removed, and where it would go.
/// Nothing happens until the user confirms — and the result never changes a classification.
public struct CommunitySearchRequest: Sendable, Hashable {
    /// The real path. Shown next to the query so the difference is visible; never sent.
    public let originalPath: String
    /// The generic pattern the query was built from.
    public let genericPattern: String
    /// Exactly the text that would be sent.
    public let query: String
    public let redactions: [PathRedactor.Redaction]
    public let destination: CommunitySearchDestination

    public init(
        originalPath: String,
        genericPattern: String,
        query: String,
        redactions: [PathRedactor.Redaction],
        destination: CommunitySearchDestination
    ) {
        self.originalPath = originalPath
        self.genericPattern = genericPattern
        self.query = query
        self.redactions = redactions
        self.destination = destination
    }

    /// The URL to open, or `nil` when the query cannot be encoded. Always https.
    public var url: URL? {
        var text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let filter = destination.siteFilter { text = "\(text) \(filter)" }
        var components = URLComponents()
        components.scheme = "https"
        components.host = CommunitySearchDestination.searchHost
        components.path = "/"
        components.queryItems = [URLQueryItem(name: "q", value: text)]
        guard let url = components.url, url.scheme == "https" else { return nil }
        return url
    }

    /// Plain-language description of what leaves this Mac, shown before the browser opens.
    public var explanation: String {
        L10n.format(
            "search.explanation",
            "OriginLens will open your browser at %@ and search for the text below. That text is all that is sent — no full path, no file names, no file contents and nothing from the scan. The search happens in your browser, and its results never change what OriginLens recommends.",
            CommunitySearchDestination.searchHost
        )
    }

    public var redactionSummary: [String] {
        redactions.isEmpty
            ? [L10n.string("search.noRedactions", "This location contains nothing personal, so nothing had to be removed.")]
            : redactions.map(\.summary)
    }
}

/// Builds privacy-preserving searches from a path.
public struct CommunitySearchQueryBuilder: Sendable {
    public let redactor: PathRedactor

    public init(redactor: PathRedactor) {
        self.redactor = redactor
    }

    public init(homeDirectory: String = SystemPaths.realHomeDirectory.path, knownNames: [String] = []) {
        self.init(redactor: PathRedactor(homeDirectory: homeDirectory, knownNames: knownNames))
    }

    public func request(for path: String, destination: CommunitySearchDestination = .web) -> CommunitySearchRequest {
        let redacted = redactor.redact(path)
        return CommunitySearchRequest(
            originalPath: path,
            genericPattern: redacted.genericPattern,
            query: redacted.terms.joined(separator: " "),
            redactions: redacted.redactions,
            destination: destination
        )
    }
}
