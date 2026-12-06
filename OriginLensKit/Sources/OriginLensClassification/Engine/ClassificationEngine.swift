import Foundation
import OriginLensCore

/// Deterministic classification in two stages.
///
/// - Stage 1 (`classify`) runs for every node during scanning. It only looks at the path, name, kind,
///   size, dates and folder markers, and returns an 8-byte `CompactClassification`.
/// - Stage 2 (`explain`) runs on demand for inspected items and cleanup candidates. It rebuilds the full,
///   explained `ClassificationResult`, adding evidence from the subtree, installed/running apps and
///   download metadata. Stage 2 can make an item stricter, and only relaxes safety for narrowly defined,
///   strongly evidenced cases (stale regenerable data, orphaned app containers, installers of installed apps).
///
/// Hard protections from `ProtectedPathPolicy` are applied in both stages and can never be relaxed.
public struct ClassificationEngine: Sendable {
    public let catalog: RuleCatalog
    public let policy: ProtectedPathPolicy
    public let homeDirectory: URL
    public let homeComponents: [String]

    public init(
        homeDirectory: URL,
        catalog: RuleCatalog = .standard,
        systemRoots: [String] = ProtectedPathPolicy.defaultSystemRoots
    ) {
        self.catalog = catalog
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.policy = ProtectedPathPolicy(homeDirectory: homeDirectory, systemRoots: systemRoots)
        self.homeComponents = PathUtilities.standardized(homeDirectory.path).lowercased()
            .split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    public func location(for path: String) -> ClassificationLocation {
        ClassificationLocation(path: path, homeComponents: homeComponents)
    }

    // MARK: - Stage 1

    public func classify(_ context: ClassificationContext, filter: RuleCatalog.ChildRuleFilter? = nil, now: Date = Date()) -> CompactClassification {
        let verdict = policy.evaluate(path: context.path)
        var inheritedRule: ClassificationRule?
        var matched: (index: UInt16, rule: ClassificationRule)?

        if let inherited = context.inherited, let rule = catalog.rule(at: inherited.ruleIndex) {
            inheritedRule = rule
            if rule.scope == .subtree {
                matched = catalog.firstRefinementMatch(for: context, rootRuleID: catalog.rootIdentifier(of: rule))
            } else {
                matched = catalog.firstTopLevelMatch(for: context, filter: filter)
            }
        } else {
            matched = catalog.firstTopLevelMatch(for: context, filter: filter)
        }

        var result: CompactClassification
        if let (index, rule) = matched {
            var traits: ClassificationTraits = [.directMatch]
            if rule.scope != .item { traits.insert(.subtreeRoot) }
            if rule.reproducible { traits.insert(.reproducible) }
            if rule.isFallback { traits.insert(.fallback) }
            var safety = rule.safety
            // A lower-priority match inside a container can never be more permissive than the container.
            if let container = inheritedRule, container.scope == .container, rule.priority < container.priority {
                safety = safety.stricter(container.safety)
            }
            result = CompactClassification(
                ruleIndex: index, category: rule.category, safety: safety,
                confidencePercent: Self.percent(rule.confidence), traits: traits
            )
        } else if let inherited = context.inherited, let rule = inheritedRule {
            var traits = inherited.traits.subtracting([.directMatch, .subtreeRoot, .policyFloor, .recentlyActive, .stale])
            traits.insert(.inherited)
            result = CompactClassification(
                ruleIndex: inherited.ruleIndex, category: rule.category, safety: rule.safety,
                confidencePercent: Self.percent(rule.confidence - 0.05), traits: traits
            )
        } else {
            result = .unclassified
        }

        if let verdict {
            if result.ruleIndex == 0 {
                result.category = verdict.category
                result.confidencePercent = 90
                result.traits.remove(.fallback)
            }
            result.safety = result.safety.stricter(verdict.floor)
            result.traits.insert(.policyFloor)
        }

        if let rule = matched?.rule ?? inheritedRule, let latest = context.latestModification {
            let days = now.timeIntervalSince(latest) / 86_400
            if days < Double(rule.activeWithinDays) { result.traits.insert(.recentlyActive) }
            if let threshold = rule.safeWhenUnmodifiedForDays, days >= Double(threshold) { result.traits.insert(.stale) }
        }
        return result
    }

    /// The classification a node's descendants should inherit.
    public static func inheritance(for node: CompactClassification, parentInherited: CompactClassification?) -> CompactClassification? {
        guard node.ruleIndex != 0 else { return parentInherited }
        if node.traits.contains(.subtreeRoot) || node.traits.contains(.inherited) { return node }
        return parentInherited
    }

    public static let unknownRuleIdentifier = "heuristic.unknown"

    static func percent(_ value: Double) -> UInt8 {
        UInt8((value.clamped(to: 0...1) * 100).rounded())
    }

    // MARK: - Stage 2

    public func explain(
        _ context: ClassificationContext,
        compact precomputed: CompactClassification? = nil,
        inventory: (any ApplicationInventory)? = nil,
        now: Date = Date()
    ) -> ClassificationResult {
        let compact = precomputed ?? classify(context, now: now)
        let verdict = policy.evaluate(path: context.path)
        let rule = catalog.rule(at: compact.ruleIndex)
        let isInherited = compact.traits.contains(.inherited)
        let claimPath = isInherited ? (context.inheritedFromPath ?? context.path) : context.path
        let origin = rule.flatMap { resolveOrigin($0, context: context, claimPath: claimPath, inventory: inventory) }

        var evidence: [Evidence] = []
        var sentences: [String] = []

        if let verdict, verdict.isHardProtected {
            evidence.append(Evidence(kind: .protection, summary: Self.protectionEvidence(verdict.reason)))
            if let rule {
                evidence += rule.evidence.map { Evidence(kind: .location, summary: $0) }
            }
            return ClassificationResult(
                category: rule?.category ?? verdict.category,
                categoryPath: rule?.categoryPath ?? [verdict.category.title],
                safetyLevel: .protected,
                confidence: 0.95,
                riskScore: 1,
                explanation: verdict.explanation,
                evidence: evidence,
                recommendedAction: .protected,
                origin: origin,
                ruleIdentifier: "policy.\(verdict.reason.rawValue)",
                isReproducible: false
            )
        }

        var safety = compact.safety
        var category = compact.category
        var categoryPath = rule?.categoryPath ?? [category.title]
        var confidence = rule.map { $0.confidence - (isInherited ? 0.05 : 0) } ?? 0.25
        var action = rule?.action ?? .review

        if let rule {
            if isInherited {
                let owner = (claimPath as NSString).lastPathComponent
                sentences.append(L10n.format("explain.inherited", "Part of “%@” (%@).", owner, rule.categoryPath.last ?? rule.category.title))
                evidence.append(Evidence(
                    kind: .location,
                    summary: L10n.format("evidence.inherited", "Inside “%@”, which OriginLens classified as %@.", owner, rule.categoryPath.joined(separator: " › "))
                ))
            }
            sentences.append(fill(rule.explanationTemplate, claimPath: claimPath, origin: origin))
            evidence += rule.evidence.map { Evidence(kind: .location, summary: $0) }
            if !rule.match.parentMarkers.isEmpty && !isInherited {
                let found = context.parentMarkers.intersection(rule.match.parentMarkers).titles
                if !found.isEmpty {
                    evidence.append(Evidence(
                        kind: .siblingMarker,
                        summary: L10n.format("evidence.parentMarkers", "The same folder contains %@.", found.joined(separator: ", ")),
                        confidenceImpact: 0.03
                    ))
                }
            }
            if !rule.match.ownMarkers.isEmpty, !isInherited, let own = context.ownMarkers {
                let found = own.intersection(rule.match.ownMarkers).titles
                if !found.isEmpty {
                    evidence.append(Evidence(
                        kind: .packageStructure,
                        summary: L10n.format("evidence.ownMarkers", "Contains %@.", found.joined(separator: ", ")),
                        confidenceImpact: 0.03
                    ))
                }
            }
            if !rule.match.extensions.isEmpty && !context.fileExtension.isEmpty {
                evidence.append(Evidence(
                    kind: .fileExtension, summary: L10n.format("evidence.extension", "File extension .%@.", context.fileExtension)
                ))
            }
            if rule.reproducible {
                evidence.append(Evidence(
                    kind: .reproducibility,
                    summary: L10n.string("evidence.reproducible", "Data of this kind is normally recreated automatically when needed."),
                    riskImpact: -0.05
                ))
            }
        } else if verdict == nil {
            category = .unknown
            categoryPath = [FileCategory.unknown.title]
            safety = safety.stricter(.unknown)
            action = .review
            sentences.append(L10n.string(
                "explain.unknown",
                "OriginLens does not recognize this item, so it is treated as important until you check it. Review it before removing anything."
            ))
            evidence.append(Evidence(
                kind: .heuristic,
                summary: L10n.string("evidence.noRule", "No classification rule matched this location, name or file type.")
            ))
        }

        if let verdict {
            evidence.append(Evidence(kind: .protection, summary: Self.protectionEvidence(verdict.reason), riskImpact: 0.05))
            safety = safety.stricter(verdict.floor)
            if rule == nil {
                category = verdict.category
                categoryPath = [verdict.category.title]
                confidence = 0.8
                action = .keep
            }
            if rule == nil || rule?.safety ?? .safe < verdict.floor {
                sentences.append(verdict.explanation)
            }
        }

        // Age and activity.
        let latest = context.latestModification
        var activelyUsed = false
        var daysUnchanged: Int?
        if let latest {
            let days = AgeFormatting.days(from: latest, to: now)
            daysUnchanged = days
            let ageText = AgeFormatting.describe(from: latest, to: now)
            let activeWindow = rule?.activeWithinDays ?? 2
            if now.timeIntervalSince(latest) < Double(activeWindow) * 86_400 {
                activelyUsed = true
                evidence.append(Evidence(
                    kind: .activity,
                    summary: context.kind.isContainer
                        ? (activeWindow == 1
                            ? L10n.string("evidence.activeContainer.day", "Something inside changed within the last day, so it appears to be in use.")
                            : L10n.format("evidence.activeContainer", "Something inside changed within the last %ld days, so it appears to be in use.", activeWindow))
                        : (activeWindow == 1
                            ? L10n.string("evidence.activeFile.day", "Modified within the last day, so it appears to be in use.")
                            : L10n.format("evidence.activeFile", "Modified within the last %ld days, so it appears to be in use.", activeWindow)),
                    riskImpact: 0.1
                ))
                if rule != nil && safety <= .reviewRequired {
                    sentences.append(L10n.string(
                        "explain.active",
                        "It changed recently, so it may be in use right now; quit the app or tool that owns it before removing it."
                    ))
                }
            } else {
                evidence.append(Evidence(
                    kind: .modificationAge,
                    summary: context.kind.isContainer
                        ? L10n.format("evidence.ageContainer", "Nothing inside has been modified in %@.", ageText)
                        : L10n.format("evidence.ageFile", "Last modified %@ ago.", ageText)
                ))
                if days >= 30 && safety <= .reviewRequired && rule != nil {
                    sentences.append(L10n.format("explain.age", "It has not been modified in %@.", ageText))
                }
            }
        }
        if let accessed = context.accessed, !context.kind.isContainer {
            evidence.append(Evidence(
                kind: .accessAge,
                summary: L10n.format(
                    "evidence.accessed", "Last opened %@ ago (macOS does not always record access dates).",
                    AgeFormatting.describe(from: accessed, to: now)
                )
            ))
        }

        // What the subtree contains.
        let exemptFromContentEscalation = rule.map { $0.reproducible || $0.packageManaged } ?? false
        if context.kind.isContainer && context.flags.contains(.containsSensitiveItems) {
            if exemptFromContentEscalation {
                evidence.append(Evidence(
                    kind: .protection,
                    summary: L10n.string("evidence.sensitiveFixtures", "Contains files named like keys or certificates. Package managers and caches often include these as test fixtures."),
                    riskImpact: 0.05
                ))
            } else {
                evidence.append(Evidence(
                    kind: .protection,
                    summary: L10n.string("evidence.sensitive", "Contains files that look like credentials or private keys."),
                    riskImpact: 0.3
                ))
                if safety < .reviewRequired { safety = .reviewRequired }
                sentences.append(L10n.string("explain.sensitive", "It contains files that look like credentials or keys, so check it before removing anything."))
            }
        }
        if context.kind.isContainer && context.flags.contains(.containsSourceControl) && rule?.id != "userdata.git-repository" {
            evidence.append(Evidence(
                kind: .siblingMarker,
                summary: L10n.string("evidence.sourceControl", "Contains a version-control repository (for example a .git folder)."),
                riskImpact: exemptFromContentEscalation ? 0.02 : 0.25
            ))
            if !exemptFromContentEscalation && safety < .reviewRequired {
                safety = .reviewRequired
                sentences.append(L10n.string("explain.sourceControl", "It contains a source-control repository, which may hold unpublished work."))
            }
        }
        if context.kind.isContainer && context.flags.contains(.containsDatabase) && !exemptFromContentEscalation {
            evidence.append(Evidence(
                kind: .siblingMarker,
                summary: L10n.string("evidence.database", "Contains database files, which often hold app data."),
                riskImpact: 0.1
            ))
        }
        if context.flags.contains(.hardLinked) || context.flags.contains(.additionalHardLink) {
            evidence.append(Evidence(
                kind: .hardLink,
                summary: L10n.string("evidence.hardLink", "This file has more than one hard link. Removing one link does not free space while another link remains.")
            ))
        }
        if context.kind == .symbolicLink {
            evidence.append(Evidence(
                kind: .symbolicLink,
                summary: L10n.string("evidence.symlink", "A symbolic link. Removing it does not remove the item it points to.")
            ))
        }

        // Owning applications.
        var ownerRunning = false
        if let rule, let inventory, !rule.ownerBundleIdentifiers.isEmpty {
            let ownerName = origin ?? rule.ownerBundleIdentifiers[0]
            if rule.ownerBundleIdentifiers.contains(where: { inventory.isRunning(bundleIdentifier: $0) }) {
                ownerRunning = true
                evidence.append(Evidence(
                    kind: .runningApplication, summary: L10n.format("evidence.running", "%@ is running right now.", ownerName), riskImpact: 0.1
                ))
                sentences.append(L10n.format("explain.quit", "Quit %@ before removing it.", ownerName))
            }
            let installed = rule.ownerBundleIdentifiers.contains(where: { inventory.isInstalled(bundleIdentifier: $0) })
            evidence.append(Evidence(
                kind: .installedApplication,
                summary: installed
                    ? L10n.format("evidence.installed", "%@ is installed.", ownerName)
                    : L10n.format("evidence.notInstalled", "%@ does not appear to be installed.", ownerName),
                riskImpact: installed ? 0 : -0.05
            ))
        }

        // Possibly orphaned sandbox containers or support folders named after bundle identifiers.
        if let rule, let inventory, !isInherited, verdict == nil,
           rule.id == "appsupport.sandbox-container" || rule.id == "appsupport.folder",
           KnownOrigins.looksLikeBundleIdentifier(context.name), !context.name.lowercased().hasPrefix("com.apple."),
           !inventory.installedApplicationNames().isEmpty {
            if inventory.isInstalled(bundleIdentifier: context.name) || inventory.isRunning(bundleIdentifier: context.name) {
                evidence.append(Evidence(
                    kind: .installedApplication,
                    summary: L10n.format("evidence.ownerInstalled", "The app %@ that owns this data is installed.", origin ?? context.name),
                    confidenceImpact: 0.05
                ))
            } else {
                evidence.append(Evidence(
                    kind: .installedApplication,
                    summary: L10n.format("evidence.orphan", "No installed app uses the identifier %@.", context.name),
                    confidenceImpact: -0.1, riskImpact: -0.15
                ))
                safety = .reviewRequired
                action = .review
                sentences.append(L10n.string(
                    "explain.orphan",
                    "No installed app with this identifier was found, so it may be left over from an app you removed. Apps installed outside the standard Applications folders are not detected, so check before removing it."
                ))
            }
        }

        // Download metadata.
        if let agent = context.quarantineAgent, !agent.isEmpty {
            evidence.append(Evidence(
                kind: .extendedAttribute,
                summary: L10n.format("evidence.quarantine", "Downloaded with %@ (from the file's quarantine information).", agent)
            ))
        }
        if let host = context.downloadSources.lazy.compactMap({ URL(string: $0)?.host }).first {
            evidence.append(Evidence(
                kind: .extendedAttribute, summary: L10n.format("evidence.whereFrom", "Downloaded from %@.", host)
            ))
        }

        // Installers for apps that are already installed.
        if let rule, rule.category == .oldInstallers, let inventory, verdict == nil,
           let appName = Self.installedApplicationMatch(forFileName: context.name, installed: inventory.installedApplicationNames()) {
            evidence.append(Evidence(
                kind: .installedApplication,
                summary: L10n.format("evidence.installerInstalled", "An app named “%@” is installed.", appName),
                confidenceImpact: 0.05, riskImpact: -0.15
            ))
            if safety == .reviewRequired, let days = daysUnchanged, days >= 14, !activelyUsed {
                safety = .lowRisk
                action = .moveToTrash
                sentences.append(L10n.string(
                    "explain.installerInstalled",
                    "An app with a matching name is already installed, so this installer is probably no longer needed."
                ))
            }
        }

        // Stale, regenerable data with no signs of use can be called safe.
        if safety == .lowRisk, let rule, let threshold = rule.safeWhenUnmodifiedForDays, let days = daysUnchanged,
           days >= threshold, !activelyUsed, !ownerRunning, verdict == nil,
           rule.ownerBundleIdentifiers.isEmpty || inventory != nil,
           !(context.flags.contains(.containsSensitiveItems) && !exemptFromContentEscalation) {
            safety = .safe
            evidence.append(Evidence(
                kind: .modificationAge,
                summary: L10n.format(
                    "evidence.stale", "Unchanged for %ld days; this kind of data is considered stale after %ld days.", days, threshold
                ),
                confidenceImpact: 0.02, riskImpact: -0.05
            ))
        }

        let size = max(context.allocatedSize, context.logicalSize)
        if size >= 100 * 1_048_576 {
            evidence.append(Evidence(kind: .size, summary: L10n.format("evidence.size", "Uses %@.", ByteFormatting.string(size))))
        }

        let finalConfidence = (confidence + evidence.reduce(0) { $0 + $1.confidenceImpact }).clamped(to: 0.05...0.99)
        let base = safety.baseRisk
        let finalRisk = (base + evidence.reduce(0) { $0 + $1.riskImpact }).clamped(to: (base * 0.8)...1)

        return ClassificationResult(
            category: category,
            categoryPath: categoryPath,
            safetyLevel: safety,
            confidence: finalConfidence,
            riskScore: finalRisk,
            explanation: sentences.joined(separator: " "),
            evidence: evidence,
            recommendedAction: action,
            origin: origin ?? context.quarantineAgent,
            ruleIdentifier: rule?.id ?? verdict.map { "policy.\($0.reason.rawValue)" } ?? Self.unknownRuleIdentifier,
            isReproducible: rule?.reproducible ?? false,
            appearsActivelyUsed: activelyUsed
        )
    }

    // MARK: - Helpers

    private func fill(_ template: String, claimPath: String, origin: String?) -> String {
        let name = (claimPath as NSString).lastPathComponent
        let parent = ((claimPath as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return template
            .replacingOccurrences(of: "{name}", with: name)
            .replacingOccurrences(of: "{origin}", with: origin ?? name)
            .replacingOccurrences(of: "{parent}", with: parent)
    }

    func resolveOrigin(_ rule: ClassificationRule, context: ClassificationContext, claimPath: String, inventory: (any ApplicationInventory)?) -> String? {
        let claimName = (claimPath as NSString).lastPathComponent
        switch rule.origin {
        case .none:
            return nil
        case .fixed(let name):
            return name
        case .nodeName:
            let base = claimName.hasSuffix(".app") ? String(claimName.dropLast(4)) : claimName
            return KnownOrigins.displayName(forFolderName: base, inventory: inventory)
        case .parentName:
            return ((claimPath as NSString).deletingLastPathComponent as NSString).lastPathComponent
        case .nodeNameWithoutHashSuffix:
            return Self.removingBuildHash(from: claimName)
        case .componentAfterAnchor(let offset):
            let original = PathUtilities.standardized(context.path).split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            let homeAnchored = rule.match.paths.contains { $0.anchor == .home }
            let start = homeAnchored ? (context.homeComponentCount ?? 0) : 0
            let index = start + offset
            guard original.indices.contains(index) else { return nil }
            return KnownOrigins.displayName(forFolderName: original[index], inventory: inventory)
        }
    }

    /// "MyApp-abcdefghijklmnopqrstuvwxyzab" -> "MyApp"
    static func removingBuildHash(from name: String) -> String {
        guard let dash = name.lastIndex(of: "-") else { return name }
        let suffix = name[name.index(after: dash)...]
        if suffix.count >= 20 && suffix.allSatisfy({ $0.isLetter && $0.isLowercase }) {
            return String(name[..<dash])
        }
        return name
    }

    static let installerNoiseTokens: Set<String> = [
        "installer", "install", "setup", "mac", "macos", "osx", "darwin", "universal", "arm64", "aarch64", "x64", "x86", "intel",
        "apple", "silicon", "latest", "release", "stable", "beta", "dmg", "pkg", "for", "the", "app", "update", "full",
    ]

    /// Matches an installer file name such as "Firefox 120.0.dmg" against installed application names.
    static func installedApplicationMatch(forFileName fileName: String, installed: Set<String>) -> String? {
        guard !installed.isEmpty else { return nil }
        let stem = (fileName as NSString).deletingPathExtension.lowercased()
        let tokens = stem.split(whereSeparator: { !$0.isLetter }).map(String.init)
            .filter { $0.count >= 2 && !installerNoiseTokens.contains($0) }
        guard let first = tokens.first, first.count >= 3 else { return nil }
        let compactInstalled = Dictionary(installed.map { ($0.lowercased().replacingOccurrences(of: " ", with: ""), $0) }, uniquingKeysWith: { a, _ in a })
        let candidates = [tokens.prefix(2).joined(), first]
        for candidate in candidates where candidate.count >= 3 {
            if let exact = compactInstalled[candidate] { return exact }
        }
        if let prefixed = compactInstalled.first(where: { $0.key.hasPrefix(first) && first.count >= 4 }) {
            return prefixed.value
        }
        return nil
    }

    static func protectionEvidence(_ reason: ProtectionReason) -> String {
        switch reason {
        case .systemLocation: L10n.string("evidence.protection.system", "Inside a protected macOS system location.")
        case .volumeRoot: L10n.string("evidence.protection.volume", "The top level of a disk.")
        case .homeDirectory: L10n.string("evidence.protection.home", "Your home folder itself.")
        case .structuralFolder: L10n.string("evidence.protection.structural", "A standard folder macOS and apps expect to exist.")
        case .keychain: L10n.string("evidence.protection.keychain", "Inside ~/Library/Keychains.")
        case .credentials: L10n.string("evidence.protection.credentials", "Named or located like credentials or private keys.")
        case .systemApplication: L10n.string("evidence.protection.systemApp", "An application that ships with macOS.")
        case .otherUsers: L10n.string("evidence.protection.otherUsers", "Inside another user's home folder.")
        case .applicationSettings: L10n.string("evidence.protection.settings", "Inside ~/Library/Preferences.")
        case .cloudSynced: L10n.string("evidence.protection.cloud", "Inside a cloud-synced folder.")
        case .personalAppData: L10n.string("evidence.protection.personal", "Inside a folder managed by a personal-data app (Mail, Messages, Photos, Safari…).")
        }
    }
}
