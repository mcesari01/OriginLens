import AppKit
import Observation
import OriginLensCleanup
import OriginLensCore
import OriginLensKnowledge
import OriginLensScanner
import OriginLensUninstall

enum AppSection: String, Hashable, CaseIterable, Identifiable {
    case overview
    case explorer
    case suggestions
    case duplicates
    case uninstall
    case review
    case history
    case diagnostics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .explorer: String(localized: "Explorer")
        case .suggestions: String(localized: "Suggestions")
        case .duplicates: String(localized: "Duplicates")
        case .uninstall: String(localized: "Uninstall")
        case .review: String(localized: "Cleanup Review")
        case .history: String(localized: "History")
        case .diagnostics: String(localized: "Diagnostics")
        }
    }

    /// Screens where an item can be selected, and therefore inspected.
    var showsInspector: Bool {
        self == .explorer || self == .suggestions
    }

    var symbolName: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .explorer: "square.grid.3x3.topleft.filled"
        case .suggestions: "sparkles"
        case .duplicates: "square.on.square"
        case .uninstall: "app.dashed"
        case .review: "checklist"
        case .history: "clock.arrow.circlepath"
        case .diagnostics: "stethoscope"
        }
    }
}

/// Explains why folder access is needed before the system panel is shown.
struct AccessRequest: Identifiable {
    let id = UUID()
    let scope: ScanScope
}

/// Root of the app state. Wires the focused controllers together; holds no business logic of its own.
@MainActor
@Observable
final class AppModel {
    var section: AppSection = .overview
    var showInspector = true
    var accessRequest: AccessRequest?
    var selectedScopeKind: ScanScopeKind
    /// What the first-launch screen will scan: the home folder or the whole startup disk.
    var firstScanChoice: ScanScopeKind = .home

    let environment: AppEnvironment
    let settings: SettingsStore
    let links: LinkController
    let banners = BannerCenter()
    let permissions: PermissionsController
    let scan: ScanController
    let suggestions: SuggestionsController
    let cleanup: CleanupController
    let duplicates: DuplicatesController
    let explorer: ExplorerController
    let inspector: InspectorController
    let uninstall: UninstallController
    let knowledge: KnowledgeController
    private var started = false

    init(environment: AppEnvironment = .make()) {
        self.environment = environment
        settings = SettingsStore(repository: environment.settingsRepository)
        links = LinkController(configuration: environment.configuration, workspace: environment.workspace)
        permissions = PermissionsController(manager: environment.permissionManager, workspace: environment.workspace)
        scan = ScanController(environment: environment)
        suggestions = SuggestionsController(classifier: environment.classifier, inventory: environment.inventory)
        cleanup = CleanupController(environment: environment)
        duplicates = DuplicatesController(hashCache: environment.hashCache, catalog: environment.classifier.catalog)
        inspector = InspectorController(classifier: environment.classifier, inventory: environment.inventory, metadata: environment.metadata)
        explorer = ExplorerController(classifier: environment.classifier, inventory: environment.inventory)
        uninstall = UninstallController(environment: environment)
        let settingsStore = settings
        knowledge = KnowledgeController(
            report: environment.loadKnowledge(),
            trust: environment.knowledgeTrust,
            installer: environment.knowledgeInstaller,
            feedbackRepository: environment.feedbackRepository,
            homeDirectory: environment.homeDirectory.path,
            applicationVersion: environment.configuration.version,
            isEnabled: { settingsStore.settings.intelligence.knowledgeBaseEnabled }
        )
        selectedScopeKind = settings.settings.lastScopeKind

        scan.onResultsChanged = { [weak self] in self?.resultsChanged() }
        cleanup.onItemsRemoved = { [weak self] paths in self?.itemsRemoved(paths) }
        cleanup.duplicateGroups = { [weak self] in self?.duplicates.groups ?? [] }
        duplicates.onGroupsChanged = { [weak self] in self?.cleanup.refreshPlan() }
        cleanup.onItemsRestored = { [weak self] in self?.banners.show(String(localized: "Restored. Rescan the folder to update sizes."), symbolName: "arrow.uturn.backward.circle") }
        applyKnowledgeProvider()
    }

    /// Opens an external link the user chose (a source, or a confirmed community search).
    @discardableResult
    func openExternal(_ url: URL) -> Bool {
        links.openExternal(url)
    }

    /// Hands the current knowledge provider to everything that explains items. Called again whenever
    /// the active pack, the user's feedback or the setting changes.
    func applyKnowledgeProvider() {
        let provider = knowledge.provider
        inspector.refiner = provider
        explorer.refiner = provider
        suggestions.refiner = provider
        uninstall.refiner = provider
    }

    func start() async {
        guard !started else { return }
        started = true
        permissions.refresh()
        let inventory = environment.inventory
        // Load the installed-app list early so explanations never wait for it.
        Task.detached(priority: .utility) { _ = inventory.installedApplicationNames() }
        await knowledge.loadFeedback()
        applyKnowledgeProvider()
        await cleanup.recoverInterruptedOperations()
        await scan.loadLastSession()
    }

    // MARK: Saved data

    /// Scans, cleanups and duplicate analysis write to the saved data, so it is not erased while one is running.
    var isWritingSavedData: Bool {
        scan.isScanning || cleanup.isExecuting || duplicates.isRunning
    }

    /// Deletes OriginLens's own saved records — scan results, cached fingerprints and the cleanup history — and
    /// never the user's files. Errors reach the caller, which shows them: nobody is told the data is gone when it
    /// is not.
    func eraseSavedData() async throws {
        try await environment.savedData.eraseSavedData()
        await cleanup.forgetErasedHistory()
    }

    // MARK: Scanning

    var scanRootPath: String? { scan.session?.scope.rootPath }

    func scope(for kind: ScanScopeKind) -> ScanScope? {
        guard let url = environment.scopeURL(for: kind) else { return nil }
        return settings.scope(kind: kind, rootURL: url)
    }

    func startScan(kind: ScanScopeKind? = nil) {
        let kind = kind ?? selectedScopeKind
        guard let scope = scope(for: kind) else {
            chooseFolderAndScan()
            return
        }
        selectedScopeKind = kind
        settings.settings.lastScopeKind = kind
        begin(scope)
    }

    func chooseFolderAndScan() {
        guard let folder = FolderPicker.chooseFolder(
            startingAt: environment.homeDirectory,
            message: String(localized: "Choose a folder or volume to scan. OriginLens reads names, sizes and dates only."),
            prompt: String(localized: "Scan")
        ) else { return }
        if permissions.isSandboxed {
            _ = try? environment.permissionManager.rememberAccess(to: folder)
        }
        // Choosing the startup disk itself is a scan of the whole Mac, with the disk's own name.
        if PathUtilities.standardized(folder.path) == "/" {
            selectedScopeKind = .startupDisk
            settings.settings.lastScopeKind = .startupDisk
            begin(settings.scope(kind: .startupDisk, rootURL: folder))
            return
        }
        let isVolume = folder.path.hasPrefix("/Volumes/") && folder.pathComponents.count == 3
        begin(settings.scope(kind: isVolume ? .volume : .custom, rootURL: folder, displayName: folder.lastPathComponent))
    }

    private func begin(_ scope: ScanScope) {
        if permissions.needsUserSelection(for: scope.rootURL) {
            accessRequest = AccessRequest(scope: scope)
            return
        }
        run(scope)
    }

    /// Called from the access explanation sheet.
    func grantAccessAndScan(_ request: AccessRequest) {
        accessRequest = nil
        guard let granted = permissions.requestAccess(to: request.scope.rootURL, named: request.scope.displayName) else { return }
        if PathUtilities.isPath(request.scope.rootPath, inside: PathUtilities.standardized(granted.path)) {
            run(request.scope)
        } else {
            run(settings.scope(kind: .custom, rootURL: granted, displayName: granted.lastPathComponent))
        }
    }

    private func run(_ scope: ScanScope) {
        do {
            try permissions.activateAccess(for: scope.rootURL)
        } catch {
            accessRequest = AccessRequest(scope: scope)
            return
        }
        explorer.reset()
        inspector.clear()
        duplicates.reset()
        suggestions.setDuplicateCandidates([])
        if cleanup.requests.contains(where: { $0.scanRootPath != scope.rootPath }) {
            cleanup.clear()
        }
        if section == .suggestions || section == .review { section = .overview }
        Task { await scan.startScan(scope: scope) }
    }

    func rescan(_ nodeID: NodeID) {
        Task { await scan.rescan(nodeID: nodeID) }
    }

    private func resultsChanged() {
        if let root = scan.session?.scope.rootURL {
            try? permissions.activateAccess(for: root)
        }
        refreshExplorer()
        if !scan.isScanning {
            suggestions.recompute(tree: scan.tree, settings: settings.settings)
        }
    }

    func refreshExplorer() {
        explorer.refresh(tree: scan.tree, sizeMode: settings.settings.sizeMode, revision: scan.treeRevision)
        inspector.load(nodeID: explorer.selectedID, tree: scan.tree, revision: scan.treeRevision)
    }

    // MARK: Selection and actions

    func show(_ nodeID: NodeID, in section: AppSection = .explorer) {
        explorer.reveal(nodeID, tree: scan.tree, sizeMode: settings.settings.sizeMode, revision: scan.treeRevision)
        inspector.load(nodeID: nodeID, tree: scan.tree, revision: scan.treeRevision)
        showInspector = true
        self.section = section
    }

    func select(_ nodeID: NodeID?) {
        explorer.selectedID = nodeID
        inspector.load(nodeID: nodeID, tree: scan.tree, revision: scan.treeRevision)
    }

    func addToReview(_ candidate: CleanupCandidate, duplicateCopyCount: Int? = nil) {
        guard let root = scanRootPath else { return }
        guard candidate.safetyLevel != .protected else {
            banners.show(String(localized: "Protected items cannot be added to a cleanup review."), symbolName: "lock.shield")
            return
        }
        cleanup.add(candidate, tree: scan.tree, scanRoot: root, duplicateCopyCount: duplicateCopyCount)
        banners.show(String(localized: "Added “\(candidate.name)” to the cleanup review."), symbolName: "checklist")
    }

    func addToReview(nodeID: NodeID) {
        guard let tree = scan.tree, let candidate = inspector.candidate(for: nodeID, tree: tree) else { return }
        addToReview(candidate)
    }

    func toggleReview(_ candidate: CleanupCandidate, duplicateCopyCount: Int? = nil) {
        if cleanup.contains(path: candidate.url.path) {
            cleanup.remove(path: candidate.url.path)
        } else {
            addToReview(candidate, duplicateCopyCount: duplicateCopyCount)
        }
    }

    /// `true` when the uninstaller cannot see the Library yet: inside the sandbox the home folder has to be
    /// granted once, and without it an app would simply appear to have left nothing behind.
    var needsHomeAccessForUninstall: Bool {
        permissions.isSandboxed && permissions.needsUserSelection(for: environment.homeDirectory)
    }

    /// Asks for access to the home folder from the uninstaller, then looks again.
    func grantHomeAccessForUninstall() {
        guard permissions.requestAccess(to: environment.homeDirectory) != nil else { return }
        Task { await uninstall.refresh() }
    }

    /// Hands the items chosen in the uninstaller to the ordinary cleanup review. Nothing is moved here:
    /// the review runs the same dry run, the same Trash-only move and the same undo as any other cleanup.
    @discardableResult
    func addUninstallItemsToReview(_ items: [UninstallItem]) -> Int {
        let homePath = PathUtilities.standardized(environment.homeDirectory.path)
        // The move itself happens in the review; it needs the same security-scoped access a scan uses.
        try? permissions.activateAccess(for: environment.homeDirectory)
        var added = 0
        for item in items {
            let path = item.leftover.path
            // Data in the Library is reviewed against the home folder; the application bundle against the
            // folder it is installed in, because that is the tree its removal stays inside.
            let root = PathUtilities.isPath(path, strictlyInside: homePath)
                ? homePath
                : (path as NSString).deletingLastPathComponent
            guard item.safetyLevel != .protected, !cleanup.contains(path: path) else { continue }
            cleanup.add(item.candidate, tree: nil, scanRoot: root)
            added += 1
        }
        if added > 0 {
            section = .review
            banners.show(String(localized: "Added \(added) items to the cleanup review."), symbolName: "checklist")
        }
        return added
    }

    func excludeFromFutureScans(path: String) {
        settings.addExclusion(path)
        banners.show(String(localized: "“\((path as NSString).lastPathComponent)” will be skipped in future scans."), symbolName: "eye.slash")
    }

    func revealInFinder(_ url: URL) {
        environment.workspace.revealInFinder([url])
    }

    func openTrash() {
        environment.workspace.openTrash(cleanup.trashFolder)
    }

    private func itemsRemoved(_ paths: [String]) {
        scan.markRemoved(paths: paths)
        suggestions.remove(paths: Set(paths))
        refreshExplorer()
    }

    func startDuplicateAnalysis() {
        guard let tree = scan.tree else { return }
        duplicates.start(tree: tree, options: settings.settings.duplicateOptions)
    }

    func publishDuplicateSuggestions() {
        let candidates = duplicates.groups.flatMap { group in
            let keep = duplicates.suggestedKeep(in: group)
            return group.copies.filter { $0.id != keep?.id }.map { duplicates.candidate(for: $0, in: group) }
        }
        suggestions.setDuplicateCandidates(candidates)
    }

    var diagnosticsBadge: Int {
        scan.session?.summary.issueCount ?? 0
    }

    var shouldOfferSupportAfterScan: Bool {
        scan.session?.state == .completed && !links.supportCardDismissed && links.isAvailable(.support)
    }
}
