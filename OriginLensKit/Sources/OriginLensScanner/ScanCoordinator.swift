import Foundation
import OriginLensClassification
import OriginLensCore

/// Outcome of a scan run.
public struct ScanResult: Sendable {
    public var session: ScanSession
    public var issues: [ScanIssue]
    /// Set when results could not be saved. The in-memory results are still valid.
    public var persistenceError: String?
}

/// Starts scans and wires the engine to persistence.
public final class ScanCoordinator: Sendable {
    public let repository: any ScanSessionRepository
    public let classifier: ClassificationEngine
    public let enumerator: any FileEnumerator
    public let metadata: MetadataCollector
    public let persistInterval: Duration
    public let maximumConcurrency: Int?

    public init(
        repository: any ScanSessionRepository,
        classifier: ClassificationEngine,
        enumerator: any FileEnumerator = BulkFileEnumerator(),
        metadata: MetadataCollector = MetadataCollector(),
        persistInterval: Duration = .seconds(2),
        maximumConcurrency: Int? = nil
    ) {
        self.repository = repository
        self.classifier = classifier
        self.enumerator = enumerator
        self.metadata = metadata
        self.persistInterval = persistInterval
        self.maximumConcurrency = maximumConcurrency
    }

    /// Creates the session and the tree. Call `ScanRun.execute()` to scan.
    public func prepare(scope: ScanScope, previousSummary: ScanSummary? = nil, now: Date = Date()) async throws -> ScanRun {
        let rootPath = scope.rootPath
        guard let rootEntry = lstatEntry(atPath: rootPath) else {
            throw ScanPreparationError.rootNotFound(rootPath)
        }
        guard rootEntry.type == .directory else {
            throw rootEntry.type == .symbolicLink ? ScanPreparationError.rootIsSymbolicLink(rootPath) : ScanPreparationError.rootNotADirectory(rootPath)
        }
        let rootContext = AncestorContextResolver(classifier: classifier, enumerator: enumerator).resolve(rootPath: rootPath, now: now)
        let tree = ScanTree(rootURL: scope.rootURL, rootClassification: rootContext.classification, rootModified: rootEntry.modified)
        let session = ScanSession(
            scope: scope, startedAt: now, state: .inProgress, ruleCatalogVersion: RuleCatalog.version,
            volume: metadata.volumeInfo(for: scope.rootURL)
        )
        try await repository.createSession(session)
        let configuration = ScanConfiguration(
            scope: scope, homeDirectory: classifier.homeDirectory, maximumConcurrency: maximumConcurrency,
            alreadyCountedMountPath: StartupDisk.dataMountReachedThroughFirmlinks(fromRoot: rootPath)
        )
        let engine = ScanEngine(tree: tree, classifier: classifier, configuration: configuration, enumerator: enumerator, now: now)
        let rootItem = ScanWorkItem(
            nodeID: .root, path: rootPath, location: classifier.location(for: rootPath), kind: rootContext.kind,
            classification: rootContext.classification, inherited: rootContext.inherited,
            inheritedFromPath: rootContext.inheritedFromPath, parentMarkers: rootContext.parentMarkers,
            identity: FileSystemIdentity(device: rootEntry.device, fileIdentifier: rootEntry.fileIdentifier)
        )
        return ScanRun(
            session: session, tree: tree, engine: engine, workItems: [rootItem], repository: repository,
            persistInterval: persistInterval, previousSummary: previousSummary
        )
    }

    /// Prepares a rescan of one folder inside an existing tree. The session keeps its identity.
    public func prepareRescan(of nodeID: NodeID, in tree: ScanTree, session: ScanSession, existingIssues: [ScanIssue] = [], now: Date = Date()) throws -> ScanRun {
        guard let context = NodeContextBuilder(classifier: classifier).workContext(for: nodeID, in: tree) else {
            throw ScanPreparationError.rescanUnavailable
        }
        guard let entry = lstatEntry(atPath: context.path), entry.type == .directory else {
            throw ScanPreparationError.rootNotFound(context.path)
        }
        guard tree.resetForRescan(nodeID) else { throw ScanPreparationError.rescanUnavailable }
        var session = session
        session.state = .inProgress
        let configuration = ScanConfiguration(
            scope: session.scope, homeDirectory: classifier.homeDirectory, maximumConcurrency: maximumConcurrency,
            alreadyCountedMountPath: StartupDisk.dataMountReachedThroughFirmlinks(fromRoot: session.scope.rootPath)
        )
        let issues = IssueCollector()
        let prefix = context.path.lowercased()
        issues.seed(existingIssues.filter { !PathUtilities.isPath($0.path.lowercased(), inside: prefix) }, counts: [:])
        let engine = ScanEngine(tree: tree, classifier: classifier, configuration: configuration, enumerator: enumerator, issues: issues, now: now)
        let item = ScanWorkItem(
            nodeID: nodeID, path: context.path, location: classifier.location(for: context.path), kind: context.kind,
            classification: context.classification, inherited: context.inherited, inheritedFromPath: context.inheritedFromPath,
            parentMarkers: context.parentMarkers, identity: FileSystemIdentity(device: entry.device, fileIdentifier: entry.fileIdentifier)
        )
        return ScanRun(
            session: session, tree: tree, engine: engine, workItems: [item], repository: repository,
            persistInterval: persistInterval, previousSummary: nil
        )
    }

    /// Loads a saved session into a tree. Reclassifies when the rule catalog changed since the scan.
    public func restore(sessionID: UUID, now: Date = Date()) async throws -> (session: ScanSession, tree: ScanTree, issues: [ScanIssue])? {
        guard let session = try await repository.session(id: sessionID) else { return nil }
        let rows = try await repository.loadNodes(sessionID: sessionID)
        guard !rows.isEmpty else { return nil }
        let tree = try ScanTree(rootURL: session.scope.rootURL, restoring: rows)
        if session.ruleCatalogVersion != RuleCatalog.version {
            TreeReclassifier.reclassify(tree, classifier: classifier, now: now)
        }
        let issues = try await repository.loadIssues(sessionID: sessionID)
        return (session, tree, issues)
    }
}

public enum ScanPreparationError: Error, LocalizedError, Equatable {
    case rootNotFound(String)
    case rootNotADirectory(String)
    case rootIsSymbolicLink(String)
    case rescanUnavailable

    public var errorDescription: String? {
        switch self {
        case .rootNotFound(let path):
            L10n.format("scanError.notFound", "“%@” could not be found or read.", (path as NSString).lastPathComponent)
        case .rootNotADirectory(let path):
            L10n.format("scanError.notDirectory", "“%@” is not a folder.", (path as NSString).lastPathComponent)
        case .rootIsSymbolicLink(let path):
            L10n.format("scanError.symlink", "“%@” is a symbolic link. Choose the folder it points to instead; OriginLens never follows links.", (path as NSString).lastPathComponent)
        case .rescanUnavailable:
            L10n.string("scanError.rescan", "This folder cannot be rescanned right now. Wait for the current scan to finish.")
        }
    }
}

/// A prepared scan. `execute()` runs it; `progress()` and `cancel()` may be called from any thread.
public final class ScanRun: @unchecked Sendable {
    public let initialSession: ScanSession
    public let tree: ScanTree
    public let engine: ScanEngine
    let workItems: [ScanWorkItem]
    let repository: any ScanSessionRepository
    let persistInterval: Duration
    let previousSummary: ScanSummary?
    private let startDate = Date()
    private let persistenceError = LockedValue<String?>(nil)
    private let finished = LockedValue(false)

    init(
        session: ScanSession,
        tree: ScanTree,
        engine: ScanEngine,
        workItems: [ScanWorkItem],
        repository: any ScanSessionRepository,
        persistInterval: Duration,
        previousSummary: ScanSummary?
    ) {
        initialSession = session
        self.tree = tree
        self.engine = engine
        self.workItems = workItems
        self.repository = repository
        self.persistInterval = persistInterval
        self.previousSummary = previousSummary
    }

    public func cancel() {
        engine.cancel()
    }

    public var isFinished: Bool { finished.value }

    public func progress() -> ScanProgress {
        let summary = tree.summary()
        var fraction: Double?
        if let previous = previousSummary, previous.fileCount > 0 {
            fraction = min(0.99, Double(summary.fileCount) / Double(previous.fileCount))
        }
        if finished.value { fraction = 1 }
        return ScanProgress(
            filesDiscovered: summary.fileCount,
            directoriesDiscovered: summary.directoryCount,
            directoriesPending: tree.pendingDirectoryCount,
            logicalBytes: summary.logicalBytes,
            allocatedBytes: summary.allocatedBytes,
            currentPath: engine.currentPath,
            issueCount: engine.issues.problemCount,
            elapsed: Date().timeIntervalSince(startDate),
            estimatedFraction: fraction,
            topCategories: Array(summary.categories.prefix(8))
        )
    }

    /// Runs the scan to completion or cancellation and persists the results.
    public func execute() async -> ScanResult {
        let sessionID = initialSession.id
        let repository = repository
        let tree = tree
        let interval = persistInterval
        let errorBox = persistenceError

        // Incremental persistence: every batch is written in one transaction, so an interrupted
        // app leaves a consistent (partial) snapshot behind.
        let persistence = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                let rows = tree.drainChangedNodes()
                guard !rows.isEmpty else { continue }
                do {
                    try await repository.upsertNodes(rows, sessionID: sessionID)
                } catch {
                    errorBox.value = error.localizedDescription
                }
            }
        }

        await engine.run(from: workItems)
        persistence.cancel()
        _ = await persistence.value

        let wasCancelled = engine.isCancelled
        if wasCancelled {
            tree.finalizeIncomplete()
        }
        finished.value = true

        var session = initialSession
        session.finishedAt = Date()
        session.state = wasCancelled ? .cancelled : .completed
        session.summary = tree.summary(issueCount: engine.issues.problemCount, issueCounts: engine.issues.countsByKind)
        let issues = engine.issues.sampledIssues
        do {
            try await repository.upsertNodes(tree.drainChangedNodes(), sessionID: sessionID)
            try await repository.saveIssues(issues, sessionID: sessionID)
            try await repository.updateSession(session)
        } catch {
            persistenceError.value = error.localizedDescription
        }
        return ScanResult(session: session, issues: issues, persistenceError: persistenceError.value)
    }
}
