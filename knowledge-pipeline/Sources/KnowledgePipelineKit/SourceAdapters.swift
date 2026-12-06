import Foundation
import OriginLensCore
import OriginLensKnowledge

/// The kinds of sources the pipeline knows how to handle. Each adapter fixes the hosts it accepts,
/// the evidence tier it may claim, and what the pipeline is allowed to do with the content.
public enum SourceAdapterKind: String, Codable, Sendable, Hashable, CaseIterable {
    case appleDocumentation
    case appleSupport
    case appleDeveloperForums
    case appleCommunity
    case vendorDocumentation
    case openSourceDocumentation
    case gitHub
    case stackExchange
    case reddit

    public var platform: String {
        switch self {
        case .appleDocumentation, .appleSupport: "apple"
        case .appleDeveloperForums: "apple-developer-forums"
        case .appleCommunity: "apple-community"
        case .vendorDocumentation: "vendor"
        case .openSourceDocumentation: "opensource"
        case .gitHub: "github"
        case .stackExchange: "stackexchange"
        case .reddit: "reddit"
        }
    }

    /// Hosts this adapter accepts. An empty list means "any host the curator registered".
    public var allowedHosts: [String] {
        switch self {
        case .appleDocumentation: ["developer.apple.com"]
        case .appleSupport: ["support.apple.com"]
        case .appleDeveloperForums: ["developer.apple.com", "forums.developer.apple.com"]
        case .appleCommunity: ["discussions.apple.com"]
        case .vendorDocumentation, .openSourceDocumentation: []
        case .gitHub: ["github.com", "gist.github.com", "chromium.googlesource.com"]
        case .stackExchange: [
            "stackoverflow.com", "superuser.com", "askubuntu.com", "serverfault.com",
            "apple.stackexchange.com", "unix.stackexchange.com", "meta.stackexchange.com",
        ]
        case .reddit: ["reddit.com", "www.reddit.com", "old.reddit.com"]
        }
    }

    /// Paths that are documentation rather than a forum thread, for adapters that host both.
    var documentationPathPrefixes: [String] {
        switch self {
        case .appleDeveloperForums: []
        case .appleDocumentation: ["/documentation", "/library", "/videos"]
        default: []
        }
    }

    public var defaultTier: EvidenceTier {
        switch self {
        case .appleDocumentation, .appleSupport: .officialDocumentation
        case .vendorDocumentation: .vendorDocumentation
        case .openSourceDocumentation: .openSourceDocumentation
        case .gitHub: .openSourceDocumentation
        case .appleDeveloperForums, .appleCommunity, .stackExchange, .reddit: .singleCommunityReport
        }
    }

    /// Tiers a curator may assign to a source of this kind.
    public var allowedTiers: [EvidenceTier] {
        switch self {
        case .appleDocumentation, .appleSupport: [.officialDocumentation]
        case .vendorDocumentation: [.vendorDocumentation, .officialDocumentation]
        case .openSourceDocumentation: [.openSourceDocumentation, .vendorDocumentation]
        case .gitHub: [.openSourceDocumentation, .singleCommunityReport]
        case .appleDeveloperForums, .appleCommunity, .stackExchange, .reddit: [.singleCommunityReport]
        }
    }

    public var defaultUsage: SourceReference.Usage {
        self == .reddit ? .linkOnly : .summarized
    }

    /// Licence text the platform requires, when it has one.
    public var requiredLicenseText: String? {
        self == .stackExchange ? "CC BY-SA 4.0" : nil
    }

    public var requiresAttribution: Bool {
        switch self {
        case .stackExchange, .reddit, .appleDeveloperForums, .appleCommunity, .gitHub: true
        default: false
        }
    }
}

/// Registers sources: checks the host, the tier, the licence and what the platform's terms allow.
public struct SourceAdapter: Sendable {
    public let inputs: PipelineInputs
    public let now: Date

    public init(inputs: PipelineInputs, now: Date = Date()) {
        self.inputs = inputs
        self.now = now
    }

    /// How long a platform-terms review stays valid before it has to be repeated.
    public static let termsReviewValidityDays = 365

    public func termsRecord(for adapter: SourceAdapterKind) -> PlatformTermsRecord? {
        inputs.platformTerms.first { $0.platform == adapter.platform }
    }

    /// Turns a curator's record into the source reference that ships in the pack.
    public func makeReference(from record: SourceRecord) -> (reference: SourceReference?, issues: [PipelineIssue]) {
        var issues: [PipelineIssue] = []
        let stage = "source"
        let host = URLNormalizer.host(of: record.url)

        if record.url.scheme?.lowercased() != "https" {
            issues.append(.error(stage, record.key, "sources must use https"))
        }
        let allowed = record.adapter.allowedHosts
        if !allowed.isEmpty, !allowed.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            issues.append(.error(stage, record.key, "host \(host) does not belong to adapter \(record.adapter.rawValue)"))
        }

        let tier = record.tier ?? record.adapter.defaultTier
        if !record.adapter.allowedTiers.contains(tier) {
            issues.append(.error(stage, record.key, "tier \(tier.rawValue) is not allowed for \(record.adapter.rawValue)"))
        }
        if tier == .communityConsensus || tier == .modelInference {
            issues.append(.error(stage, record.key, "\(tier.rawValue) is computed from several sources and cannot be assigned to one"))
        }

        // The platform's terms must have been reviewed by a human, recently.
        guard let terms = termsRecord(for: record.adapter) else {
            issues.append(.error(stage, record.key, "no platform-terms review exists for \(record.adapter.platform); review the terms first"))
            return (nil, issues)
        }
        if terms.enabled == false {
            issues.append(.error(
                stage, record.key,
                "the \(terms.platform) adapter is disabled: nobody has confirmed that platform's current terms, so its sources cannot be used"
            ))
            return (nil, issues)
        }
        if let reviewed = DateParsing.parse(terms.reviewedAt) {
            let age = now.timeIntervalSince(reviewed) / 86_400
            if age > Double(Self.termsReviewValidityDays) {
                issues.append(.error(stage, record.key, "the terms review for \(terms.platform) is \(Int(age)) days old; review them again"))
            }
        } else {
            issues.append(.error(stage, record.key, "the terms review for \(terms.platform) has no valid date"))
        }

        var usage = record.usage ?? record.adapter.defaultUsage
        switch terms.decision {
        case .doNotUse:
            issues.append(.error(stage, record.key, "the terms review for \(terms.platform) says this platform must not be used"))
            return (nil, issues)
        case .linkOnly:
            if usage != .linkOnly {
                issues.append(.warning(stage, record.key, "the terms review for \(terms.platform) allows links only; usage was changed to linkOnly"))
            }
            usage = .linkOnly
        case .summariesAllowed:
            break
        }

        if record.adapter.requiresAttribution, (record.attributionText ?? "").isEmpty {
            issues.append(.error(stage, record.key, "\(record.adapter.rawValue) sources must record attribution text"))
        }
        if let required = record.adapter.requiredLicenseText {
            if record.licenseText?.localizedCaseInsensitiveContains("CC BY-SA") != true {
                issues.append(.error(stage, record.key, "\(record.adapter.rawValue) sources must record their licence (\(required))"))
            }
        }
        if let requirement = terms.licenseRequirement, (record.licenseText ?? "").isEmpty {
            issues.append(.error(stage, record.key, "the terms review requires a licence to be recorded: \(requirement)"))
        }
        if record.title.trimmingCharacters(in: .whitespaces).isEmpty || record.publisher.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(.error(stage, record.key, "a source needs a title written by the curator and a publisher"))
        }
        guard let retrievedAt = DateParsing.parse(record.retrievedAt) else {
            issues.append(.error(stage, record.key, "retrievedAt “\(record.retrievedAt)” is not a date"))
            return (nil, issues)
        }
        if retrievedAt > now.addingTimeInterval(86_400) {
            issues.append(.error(stage, record.key, "retrievedAt is in the future"))
        }

        let reference = SourceReference(
            id: DeterministicIdentifier.uuid(for: "source:" + URLNormalizer.canonical(record.url)),
            title: ContentNormalizer.normalize(record.title),
            url: record.url,
            publisher: record.publisher,
            tier: tier,
            publishedAt: record.publishedAt.flatMap(DateParsing.parse),
            retrievedAt: retrievedAt,
            attributionText: record.attributionText.map(ContentNormalizer.normalize),
            licenseText: record.licenseText,
            usage: usage
        )
        return (issues.hasErrors ? nil : reference, issues)
    }

    /// Finds sources that are really the same page registered twice.
    public func duplicates() -> [PipelineIssue] {
        var byCanonical: [String: String] = [:]
        var issues: [PipelineIssue] = []
        for record in inputs.sources {
            let canonical = URLNormalizer.canonical(record.url)
            if let existing = byCanonical[canonical] {
                issues.append(.warning(
                    "duplicates", record.key,
                    "the same page is registered as “\(existing)”; both links count as one independent source"
                ))
            } else {
                byCanonical[canonical] = record.key
            }
        }
        return issues
    }
}

/// Stable identifiers so that rebuilding a pack does not renumber everything.
public enum DeterministicIdentifier {
    public static func uuid(for key: String) -> UUID {
        var digest = Array(SHA256Digest.bytes(of: key))
        digest[6] = (digest[6] & 0x0F) | 0x50
        digest[8] = (digest[8] & 0x3F) | 0x80
        var value = uuid_t(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &value) { raw in
            raw.copyBytes(from: digest.prefix(16))
        }
        return UUID(uuid: value)
    }
}
