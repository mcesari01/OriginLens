import Foundation
import OriginLensClassification
import OriginLensCore
import os

/// Options derived from a `ScanScope` and user settings.
public struct ScanConfiguration: Sendable {
    public var retentionThreshold: Int64
    public var maximumConcurrency: Int
    public var crossesVolumes: Bool
    public var includesAppContainers: Bool
    /// Lower-cased, standardized absolute paths.
    public var exclusions: Set<String>
    public var homeDirectory: URL
    /// The startup disk's Data volume mount point, when the scan covers the whole disk and so reaches that
    /// volume through the firmlinks (see `StartupDisk`).
    public var alreadyCountedMountPath: String?

    public init(scope: ScanScope, homeDirectory: URL, maximumConcurrency: Int? = nil, alreadyCountedMountPath: String? = nil) {
        retentionThreshold = max(0, scope.retentionThreshold)
        self.maximumConcurrency = maximumConcurrency ?? max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
        crossesVolumes = scope.crossesVolumes
        includesAppContainers = scope.includesAppContainers
        exclusions = Set(scope.exclusions.map { PathUtilities.standardized($0).lowercased() })
        self.homeDirectory = homeDirectory
        self.alreadyCountedMountPath = alreadyCountedMountPath.map { PathUtilities.standardized($0).lowercased() }
    }

    /// What to do with the folder at `path`, which leads onto another volume.
    func crossing(into path: String) -> VolumeCrossing {
        if path.lowercased() == alreadyCountedMountPath { return .alreadyCounted }
        return crossesVolumes ? .enter : .skip
    }
}

/// One directory waiting to be listed.
public struct ScanWorkItem: Sendable {
    public var nodeID: NodeID
    public var path: String
    public var location: ClassificationLocation
    public var kind: NodeKind
    /// Stage 1 classification of the directory itself.
    public var classification: CompactClassification
    /// Classification the directory inherited from its ancestors, if any.
    public var inherited: CompactClassification?
    public var inheritedFromPath: String?
    /// Markers of the directory's parent.
    public var parentMarkers: ProjectMarkers
    public var identity: FileSystemIdentity?

    public init(
        nodeID: NodeID,
        path: String,
        location: ClassificationLocation,
        kind: NodeKind,
        classification: CompactClassification,
        inherited: CompactClassification?,
        inheritedFromPath: String?,
        parentMarkers: ProjectMarkers,
        identity: FileSystemIdentity?
    ) {
        self.nodeID = nodeID
        self.path = path
        self.location = location
        self.kind = kind
        self.classification = classification
        self.inherited = inherited
        self.inheritedFromPath = inheritedFromPath
        self.parentMarkers = parentMarkers
        self.identity = identity
    }
}

/// The stage 1 inventory engine.
///
/// Lists directories on a bounded pool of dedicated threads (blocking file-system calls never run on the
/// Swift concurrency pool or the main thread), classifies every entry with the deterministic rules and
/// streams listings into a `ScanTree`, so partial results are visible immediately.
///
/// Security decisions:
/// - symbolic links are recorded but never followed, and directories are opened with `O_NOFOLLOW` and
///   verified against the identity observed when they were discovered — except a firmlink or a mount point the
///   scan may enter, which by definition opens onto a different folder than the one listed;
/// - other volumes mounted inside the scope are not entered unless explicitly allowed. The one crossing made
///   without asking is the startup disk's firmlinks from its System volume into its Data volume, which macOS
///   presents as one disk (see `StartupDisk`);
/// - other apps' sandbox containers are skipped unless the user opted in (macOS asks for consent);
/// - online-only cloud folders are not opened, so a scan never makes a cloud provider download anything.
public final class ScanEngine: @unchecked Sendable {
    public let tree: ScanTree
    public let classifier: ClassificationEngine
    public let configuration: ScanConfiguration
    public let issues: IssueCollector
    let enumerator: any FileEnumerator
    let sizes = SizeCalculator()
    private let queue = ScanWorkQueue<ScanWorkItem>()
    private let cancelled = LockedValue(false)
    private let current = LockedValue("")
    private let listedDirectories = LockedValue(0)
    private let ownMarkerBits: ProjectMarkers
    private let gatedContainerParents: Set<String>
    private let now: Date

    public init(
        tree: ScanTree,
        classifier: ClassificationEngine,
        configuration: ScanConfiguration,
        enumerator: any FileEnumerator = BulkFileEnumerator(),
        issues: IssueCollector = IssueCollector(),
        now: Date = Date()
    ) {
        self.tree = tree
        self.classifier = classifier
        self.configuration = configuration
        self.enumerator = enumerator
        self.issues = issues
        self.now = now
        ownMarkerBits = classifier.catalog.ownMarkerBits
        let home = PathUtilities.standardized(configuration.homeDirectory.path).lowercased()
        gatedContainerParents = [home + "/library/containers", home + "/library/group containers"]
    }

    public var isCancelled: Bool { cancelled.value }
    public var currentPath: String { current.value }
    public var directoriesListed: Int { listedDirectories.value }

    public func cancel() {
        cancelled.value = true
        queue.close()
    }

    /// Scans until all work is done or the scan is cancelled.
    public func run(from items: [ScanWorkItem]) async {
        queue.push(items)
        let workerCount = max(1, configuration.maximumConcurrency)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let group = DispatchGroup()
                for index in 0..<workerCount {
                    group.enter()
                    let thread = Thread { [self] in
                        while let item = queue.pop() {
                            let children = autoreleasepool { process(item) }
                            queue.push(children)
                            queue.finishItem()
                        }
                        group.leave()
                    }
                    thread.name = "OriginLens.Scanner.\(index)"
                    thread.qualityOfService = .userInitiated
                    thread.stackSize = 1 << 21
                    thread.start()
                }
                group.notify(queue: .global(qos: .userInitiated)) {
                    continuation.resume()
                }
            }
        } onCancel: {
            cancel()
        }
    }

    // MARK: - Listing

    func process(_ item: ScanWorkItem) -> [ScanWorkItem] {
        guard !isCancelled else { return [] }
        current.value = item.path

        var rawEntries: [RawEntry] = []
        var markerAccumulator = MarkerAccumulator()
        guard let listing = list(item, into: &rawEntries, markers: &markerAccumulator) else { return [] }
        // A cancelled listing is left pending and becomes "partial" when the scan is finalized.
        guard !isCancelled else { return [] }
        listedDirectories.mutate { $0 += 1 }

        let markers = markerAccumulator.markers
        var directoryClassification = item.classification
        var refined: CompactClassification?
        if !markers.intersection(ownMarkerBits).isEmpty {
            let context = ClassificationContext(
                location: item.location, kind: item.kind, flags: item.kind == .package ? [.directory, .package] : [.directory],
                parentMarkers: item.parentMarkers, ownMarkers: markers, inherited: item.inherited, inheritedFromPath: item.inheritedFromPath
            )
            let result = classifier.classify(context, now: now)
            if result != directoryClassification {
                directoryClassification = result
                refined = result
            }
        }

        let childInherited = ClassificationEngine.inheritance(for: directoryClassification, parentInherited: item.inherited)
        let childInheritedFrom = directoryClassification.traits.contains(.subtreeRoot) ? item.path : item.inheritedFromPath
        let filter = classifier.catalog.childRuleFilter(for: item.location)
        let gateContainers = !configuration.includesAppContainers && gatedContainerParents.contains(item.path.lowercased())

        var insertions: [NodeInsertion] = []
        insertions.reserveCapacity(min(rawEntries.count, 256))
        var pending: [(
            index: Int, entry: RawEntry, identity: FileSystemIdentity?, location: ClassificationLocation, kind: NodeKind,
            classification: CompactClassification
        )] = []
        var smallGroups: [SmallItemsSummary] = []
        var smallGroupIndex: [FileCategory: Int] = [:]
        var skippedContainers = false

        for entry in rawEntries {
            let childPath = PathUtilities.appending(entry.name, to: item.path)
            if entry.errorCode != 0 {
                issues.record(ListingError(errno: entry.errorCode).issueKind, path: childPath, detail: nil)
                continue
            }
            var flags: NodeFlags = []
            let kind: NodeKind
            switch entry.type {
            case .directory:
                if PackageDetector.isPackage(directoryName: entry.name) {
                    flags = [.directory, .package]
                    kind = .package
                } else {
                    flags = [.directory]
                    kind = .directory
                }
            case .symbolicLink:
                flags = [.symbolicLink]
                kind = .symbolicLink
            case .file, .other:
                kind = .file
            }
            if entry.isHidden { flags.insert(.hidden) }
            if entry.isDataless { flags.insert(.dataless) }
            if entry.isCompressed { flags.insert(.compressed) }

            let contribution = sizes.contribution(of: entry)
            if contribution.isHardLinked { flags.insert(.hardLinked) }
            if contribution.isAdditionalLink { flags.insert(.additionalHardLink) }

            let location = item.location.appending(entry.name, homeComponents: classifier.homeComponents)
            let context = ClassificationContext(
                location: location,
                name: entry.name,
                kind: kind,
                flags: flags,
                logicalSize: contribution.logical,
                allocatedSize: contribution.allocated,
                modified: Date(storedInterval: entry.modified),
                accessed: Date(storedInterval: entry.accessed),
                created: Date(storedInterval: entry.created),
                parentMarkers: markers,
                inherited: childInherited,
                inheritedFromPath: childInheritedFrom
            )
            let classification = classifier.classify(context, filter: filter, now: now)

            switch entry.type {
            case .directory:
                var state = ScanState.pending
                // A firmlink or a mount point is listed as the folder it covers: opening it reveals a different
                // folder, which is expected, so its identity is not checked. Everything else is.
                var crossing: VolumeCrossing?
                if entry.isFirmlink {
                    crossing = .enter
                } else if entry.isMountPoint || entry.device != listing.device {
                    crossing = configuration.crossing(into: childPath)
                }
                if let crossing, crossing != .enter {
                    state = .skipped
                    flags.insert(.mountPoint)
                    issues.record(crossing == .alreadyCounted ? .alreadyCounted : .mountPointSkipped, path: childPath)
                } else if entry.isDataless {
                    // An online-only cloud folder. Listing it would make the provider fetch its contents from
                    // the network (and time out when the provider is not running); it holds nothing locally.
                    state = .skipped
                    issues.record(.onlineOnly, path: childPath)
                } else if configuration.exclusions.contains(childPath.lowercased()) {
                    state = .skipped
                    flags.insert(.excluded)
                    issues.record(.excluded, path: childPath)
                } else if gateContainers {
                    state = .skipped
                    skippedContainers = true
                }
                if state == .pending {
                    let identity = crossing == nil ? FileSystemIdentity(device: entry.device, fileIdentifier: entry.fileIdentifier) : nil
                    pending.append((insertions.count, entry, identity, location, kind, classification))
                }
                insertions.append(insertion(entry, flags: flags, state: state, contribution: contribution, classification: classification))
            case .symbolicLink:
                issues.record(.symbolicLinkNotFollowed, path: childPath)
                insertions.append(insertion(entry, flags: flags, state: .skipped, contribution: contribution, classification: classification))
            case .file, .other:
                let retained = contribution.allocated >= configuration.retentionThreshold
                    || contribution.logical >= configuration.retentionThreshold
                if retained {
                    insertions.append(insertion(entry, flags: flags, state: .complete, contribution: contribution, classification: classification))
                } else {
                    let groupIndex: Int
                    if let existing = smallGroupIndex[classification.category] {
                        groupIndex = existing
                    } else {
                        groupIndex = smallGroups.count
                        smallGroupIndex[classification.category] = groupIndex
                        smallGroups.append(SmallItemsSummary(classification: classification))
                    }
                    smallGroups[groupIndex].count += 1
                    smallGroups[groupIndex].logicalSize += contribution.logical
                    smallGroups[groupIndex].allocatedSize += contribution.allocated
                    smallGroups[groupIndex].newestModified = max(smallGroups[groupIndex].newestModified, entry.modified)
                    if classification.safety > smallGroups[groupIndex].classification.safety {
                        smallGroups[groupIndex].classification.safety = classification.safety
                    }
                }
            }
        }
        if skippedContainers {
            issues.record(.appContainersSkipped, path: item.path)
        }

        let ids = tree.apply(DirectoryListing(
            directory: item.nodeID,
            entries: insertions,
            smallItems: smallGroups,
            markers: markers,
            propagatingFlags: markerAccumulator.propagatingFlags,
            refinedClassification: refined
        ))
        guard ids.count == insertions.count else { return [] }

        return pending.map { child in
            ScanWorkItem(
                nodeID: ids[child.index],
                path: PathUtilities.appending(child.entry.name, to: item.path),
                location: child.location,
                kind: child.kind,
                classification: child.classification,
                inherited: childInherited,
                inheritedFromPath: childInheritedFrom,
                parentMarkers: markers,
                identity: child.identity
            )
        }
    }

    /// Lists `item` and returns the identity of the directory that was read, or `nil` after recording why it was
    /// not read. A folder that the listing did not show as a mount point but that opens onto another volume is
    /// treated like one.
    private func list(_ item: ScanWorkItem, into entries: inout [RawEntry], markers: inout MarkerAccumulator) -> FileSystemIdentity? {
        var expected = item.identity
        var crossed = false
        while true {
            do {
                return try enumerator.listDirectory(atPath: item.path, expected: expected) { entry in
                    entries.append(entry)
                    markers.observe(name: entry.name, isDirectory: entry.type == .directory)
                }
            } catch {
                // One crossing at most: what was opened is re-checked, so a second change is a race.
                if case .otherVolume(let target) = error, !crossed {
                    switch configuration.crossing(into: item.path) {
                    case .enter:
                        crossed = true
                        expected = target
                        entries.removeAll()
                        markers = MarkerAccumulator()
                        continue
                    case .alreadyCounted:
                        tree.markUnlistable(item.nodeID, state: .skipped, adding: .mountPoint)
                        issues.record(.alreadyCounted, path: item.path)
                        return nil
                    case .skip:
                        tree.markUnlistable(item.nodeID, state: .skipped, adding: .mountPoint)
                        issues.record(.mountPointSkipped, path: item.path)
                        return nil
                    }
                }
                let state: ScanState
                switch error {
                case .symbolicLink, .identityChanged, .otherVolume: state = .skipped
                default: state = .inaccessible
                }
                tree.markUnlistable(item.nodeID, state: state)
                issues.record(error.issueKind, path: item.path, detail: error.detail)
                return nil
            }
        }
    }

    private func insertion(
        _ entry: RawEntry, flags: NodeFlags, state: ScanState, contribution: SizeCalculator.Contribution, classification: CompactClassification
    ) -> NodeInsertion {
        NodeInsertion(
            name: entry.name,
            flags: flags,
            state: state,
            logicalSize: contribution.logical,
            allocatedSize: contribution.allocated,
            modified: entry.modified,
            accessed: entry.accessed,
            created: entry.created,
            fileIdentifier: entry.fileIdentifier,
            classification: classification
        )
    }
}

/// Classifies the ancestors of a scan root so that scanning a sub-folder (for example one cache folder)
/// yields the same classification as scanning the whole home folder.
public struct AncestorContextResolver: Sendable {
    public let classifier: ClassificationEngine
    public let enumerator: any FileEnumerator

    public init(classifier: ClassificationEngine, enumerator: any FileEnumerator = BulkFileEnumerator()) {
        self.classifier = classifier
        self.enumerator = enumerator
    }

    public struct RootContext: Sendable {
        public var classification: CompactClassification
        public var inherited: CompactClassification?
        public var inheritedFromPath: String?
        public var parentMarkers: ProjectMarkers
        public var kind: NodeKind
        public var identity: FileSystemIdentity?
        public var modified: Double
    }

    public func resolve(rootPath rawRoot: String, now: Date = Date()) -> RootContext {
        let root = PathUtilities.standardized(rawRoot)
        let home = PathUtilities.standardized(classifier.homeDirectory.path)
        let start = PathUtilities.isPath(root, inside: home) ? home : "/"
        let relative = PathUtilities.relativeComponents(of: root, to: start) ?? []

        var chain: [String] = [start]
        var path = start
        for component in relative {
            path = PathUtilities.appending(component, to: path)
            chain.append(path)
        }

        var inherited: CompactClassification?
        var inheritedFrom: String?
        var parentMarkers: ProjectMarkers = []
        var result = RootContext(classification: .unclassified, inherited: nil, inheritedFromPath: nil, parentMarkers: [], kind: .directory, identity: nil, modified: 0)
        for (offset, ancestor) in chain.enumerated() {
            let isRoot = offset == chain.count - 1
            let name = ancestor == "/" ? "/" : (ancestor as NSString).lastPathComponent
            let kind: NodeKind = PackageDetector.isPackage(directoryName: name) ? .package : .directory
            let stat = lstatEntry(atPath: ancestor)
            var context = ClassificationContext(
                location: classifier.location(for: ancestor), name: name, kind: kind,
                flags: kind == .package ? [.directory, .package] : [.directory],
                modified: stat.flatMap { Date(storedInterval: $0.modified) },
                parentMarkers: parentMarkers, inherited: inherited, inheritedFromPath: inheritedFrom
            )
            // Markers of non-root ancestors are needed for their children; the root's own markers are
            // discovered by the scan itself.
            var markers: ProjectMarkers = []
            if !isRoot {
                var accumulator = MarkerAccumulator()
                _ = try? enumerator.listDirectory(atPath: ancestor, expected: nil) { entry in
                    accumulator.observe(name: entry.name, isDirectory: entry.type == .directory)
                }
                markers = accumulator.markers
                context.ownMarkers = markers
            }
            let classification = classifier.classify(context, now: now)
            if isRoot {
                result = RootContext(
                    classification: classification, inherited: inherited, inheritedFromPath: inheritedFrom,
                    parentMarkers: parentMarkers, kind: kind,
                    identity: stat.map { FileSystemIdentity(device: $0.device, fileIdentifier: $0.fileIdentifier) },
                    modified: stat?.modified ?? 0
                )
            } else {
                let next = ClassificationEngine.inheritance(for: classification, parentInherited: inherited)
                if classification.traits.contains(.subtreeRoot) { inheritedFrom = ancestor }
                inherited = next
                parentMarkers = markers
            }
        }
        return result
    }
}
