import Foundation
import OriginLensClassification
import OriginLensCore

/// Why OriginLens will not uninstall an application.
public enum UninstallRefusal: Sendable, Hashable {
    case applicationIsRunning(String)
    case systemApplication
    case protectedLocation(String)

    public var explanation: String {
        switch self {
        case .applicationIsRunning(let name):
            L10n.format("uninstall.running", "%@ is running. Quit it first: removing an app's data while it is open can lose unsaved work and make the app write it all back.", name)
        case .systemApplication:
            L10n.string("uninstall.system", "This app is part of macOS. OriginLens never removes system software — use the App Store or Apple's instructions instead.")
        case .protectedLocation(let detail):
            detail
        }
    }
}

/// An item of an uninstall, with the reasoning that applies to it.
public struct UninstallItem: Identifiable, Sendable {
    public let leftover: LeftoverItem
    public let classification: ClassificationResult

    public init(leftover: LeftoverItem, classification: ClassificationResult) {
        self.leftover = leftover
        self.classification = classification
    }

    public var id: String { leftover.id }
    public var url: URL { leftover.url }
    public var name: String { leftover.name }
    public var kind: LeftoverKind { leftover.kind }
    public var match: LeftoverMatch { leftover.match }
    public var allocatedBytes: Int64 { leftover.allocatedBytes }
    public var safetyLevel: SafetyLevel { classification.safetyLevel }

    /// Whether OriginLens selects this item for you. Everything that is not clearly regenerable, and
    /// everything found only by name, stays unselected until you choose it.
    public var isSelectedByDefault: Bool {
        guard leftover.match.isCertain else { return false }
        switch leftover.kind {
        case .caches, .savedState, .logs, .webData, .autosave: return safetyLevel <= .lowRisk
        default: return false
        }
    }

    /// The same candidate type the rest of OriginLens reviews, so an uninstall goes through the ordinary
    /// dry run, Trash move, journal and undo.
    public var candidate: CleanupCandidate {
        CleanupCandidate(
            nodeID: nil,
            url: leftover.url,
            name: leftover.name,
            kind: leftover.isDirectory ? (leftover.kind == .applicationBundle ? .package : .directory) : .file,
            allocatedBytes: leftover.allocatedBytes,
            logicalBytes: leftover.logicalBytes,
            classification: classification,
            group: safetyLevel <= .lowRisk ? .safeCleanup : .reviewRecommended,
            modifiedAt: leftover.modifiedAt,
            accessedAt: nil,
            appearsActivelyUsed: classification.appearsActivelyUsed
        )
    }
}

/// An item that was found but will not be offered.
public struct ExcludedLeftover: Identifiable, Sendable {
    public let leftover: LeftoverItem
    public let reason: String

    public init(leftover: LeftoverItem, reason: String) {
        self.leftover = leftover
        self.reason = reason
    }

    public var id: String { leftover.id }
}

/// Everything OriginLens knows about removing one application.
public struct UninstallAssessment: Sendable {
    public let application: InstalledApplication
    public let refusal: UninstallRefusal?
    /// The application bundle itself, when it may be offered.
    public let bundle: UninstallItem?
    /// What the application left in the Library.
    public let leftovers: [UninstallItem]
    /// Found, but protected. Shown with the reason rather than hidden.
    public let excluded: [ExcludedLeftover]

    public init(
        application: InstalledApplication,
        refusal: UninstallRefusal? = nil,
        bundle: UninstallItem? = nil,
        leftovers: [UninstallItem] = [],
        excluded: [ExcludedLeftover] = []
    ) {
        self.application = application
        self.refusal = refusal
        self.bundle = bundle
        self.leftovers = leftovers
        self.excluded = excluded
    }

    public var allItems: [UninstallItem] { (bundle.map { [$0] } ?? []) + leftovers }
    public var totalBytes: Int64 { allItems.reduce(0) { $0 + $1.allocatedBytes } }
    public var leftoverBytes: Int64 { leftovers.reduce(0) { $0 + $1.allocatedBytes } }
    /// `false` while something blocks the uninstall; the items are still listed so the user can see them.
    public var canProceed: Bool { refusal == nil && !allItems.isEmpty }
    public var defaultSelection: Set<String> { Set(allItems.filter(\.isSelectedByDefault).map(\.id)) }
}

/// Builds an `UninstallAssessment`: finds the application's data, runs it through the ordinary
/// classification (so every item carries the same evidence and safety level as anywhere else in the app),
/// and refuses outright when removal must not be offered at all.
public struct UninstallAssessor: Sendable {
    public let classifier: ClassificationEngine
    public let locator: LeftoverLocator
    public let inventory: (any ApplicationInventory)?
    public let refiner: (any ClassificationRefiner)?

    public init(
        classifier: ClassificationEngine,
        locator: LeftoverLocator? = nil,
        inventory: (any ApplicationInventory)? = nil,
        refiner: (any ClassificationRefiner)? = nil
    ) {
        self.classifier = classifier
        self.locator = locator ?? LeftoverLocator(homeDirectory: classifier.homeDirectory)
        self.inventory = inventory
        self.refiner = refiner
    }

    public func assess(_ application: InstalledApplication, now: Date = Date()) -> UninstallAssessment {
        if application.isSystemApplication {
            return UninstallAssessment(application: application, refusal: .systemApplication)
        }
        if let verdict = classifier.policy.evaluate(path: application.path), verdict.isHardProtected {
            return UninstallAssessment(application: application, refusal: .protectedLocation(verdict.explanation))
        }

        var refusal: UninstallRefusal?
        if inventory?.isRunning(bundleIdentifier: application.bundleIdentifier) == true {
            refusal = .applicationIsRunning(application.name)
        }

        var leftovers: [UninstallItem] = []
        var excluded: [ExcludedLeftover] = []
        for leftover in locator.leftovers(for: application) {
            if let verdict = classifier.policy.evaluate(path: leftover.path), verdict.isHardProtected {
                excluded.append(ExcludedLeftover(leftover: leftover, reason: verdict.explanation))
                continue
            }
            leftovers.append(UninstallItem(leftover: leftover, classification: classify(leftover, application: application, now: now)))
        }

        var bundle: UninstallItem?
        if let measured = locator.measure(application.url, kind: .applicationBundle, match: .applicationBundle) {
            bundle = UninstallItem(leftover: measured, classification: classify(measured, application: application, now: now))
        }

        return UninstallAssessment(
            application: application, refusal: refusal, bundle: bundle, leftovers: leftovers, excluded: excluded
        )
    }

    private func classify(_ leftover: LeftoverItem, application: InstalledApplication, now: Date) -> ClassificationResult {
        var flags: NodeFlags = []
        if leftover.isDirectory { flags.insert(.directory) }
        if leftover.kind == .applicationBundle { flags.insert(.package) }
        let context = ClassificationContext(
            location: classifier.location(for: leftover.path),
            kind: leftover.isDirectory ? (leftover.kind == .applicationBundle ? .package : .directory) : .file,
            flags: flags,
            logicalSize: leftover.logicalBytes,
            allocatedSize: leftover.allocatedBytes,
            modified: leftover.modifiedAt,
            newestModified: leftover.newestModifiedAt,
            fileCount: leftover.itemCount,
            bundleIdentifier: application.bundleIdentifier
        )
        let baseline = classifier.explain(context, inventory: inventory, now: now)
        guard let refiner else { return baseline }
        let refined = refiner.refine(baseline, context: context, inventory: inventory, now: now)
        return SafetyGuard.constrainRefinement(baseline: baseline, refined: refined)
    }
}
