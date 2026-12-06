import Foundation
import Observation
import OriginLensClassification
import OriginLensCore
import OriginLensScanner

/// A block in the storage map.
struct MapTile: Identifiable, Hashable {
    enum Identity: Hashable {
        case node(NodeID)
        case others
    }

    struct Inner: Hashable {
        let size: Int64
        let category: FileCategory
        let safety: SafetyLevel
    }

    let identity: Identity
    let name: String
    let size: Int64
    /// The item's own category.
    let category: FileCategory
    /// Color family: the item's own category, or for unrecognized folders the category that uses most space inside.
    let displayCategory: FileCategory
    var safety: SafetyLevel
    let kind: NodeKind
    let state: ScanState
    let flags: NodeFlags
    let itemCount: Int
    let inner: [Inner]
    /// For the `.others` block: the items it stands for, too many or too small to show one by one.
    var members: [NodeID] = []

    var id: Identity { identity }

    var nodeID: NodeID? {
        if case .node(let id) = identity { return id }
        return nil
    }

    var isDrillable: Bool {
        nodeID != nil && kind.isContainer && !flags.contains(.removed) && itemCount > 0
    }

    /// The block that stands for items the map cannot show one by one; clicking it lists them.
    static func others(count: Int, size: Int64, members: [NodeID]) -> MapTile {
        MapTile(
            identity: .others, name: String(localized: "\(count) more items"), size: size, category: .unknown,
            displayCategory: .unknown, safety: .reviewRequired, kind: .smallItems, state: .complete, flags: [.smallItems],
            itemCount: count, inner: [], members: members
        )
    }
}

/// Everything the explorer shows for the focused folder, computed off the tree in one synchronized pass.
struct ExplorerSnapshot {
    let focus: FileNode
    let breadcrumbs: [FileNode]
    var tiles: [MapTile]
    let rows: [FileNode]
    let revision: Int
    /// Stage 2 safety for visible items (computed in the background); falls back to stage 1.
    var effectiveSafety: [NodeID: SafetyLevel] = [:]

    func safety(for node: FileNode) -> SafetyLevel {
        effectiveSafety[node.id] ?? node.safetyLevel
    }

    static let maximumTiles = 120
    static let maximumInner = 36

    static func make(tree: ScanTree, focus: NodeID, sizeMode: SizeMode, revision: Int) -> ExplorerSnapshot? {
        tree.read { reader in
            guard reader.contains(focus), let focusNode = reader.fileNode(focus) else { return nil }
            let breadcrumbs = reader.ancestorIDs(of: focus).compactMap { reader.fileNode($0) }
            let childIDs = reader.childIDs(of: focus).filter { !reader.isRemoved($0) }
            let rows = childIDs.compactMap { reader.fileNode($0) }.sorted { $0.size(for: sizeMode) > $1.size(for: sizeMode) }

            /// Category that best describes what a node holds: its own when a specific rule recognized it,
            /// otherwise (for structural or unrecognized folders) the category of its largest child, a few levels deep.
            var memo: [NodeID: FileCategory] = [:]
            func resolvedCategory(_ id: NodeID, depth: Int = 0) -> FileCategory {
                if let cached = memo[id] { return cached }
                let classification = reader.classification(of: id)
                let recognised = classification.ruleIndex != 0 && !classification.traits.contains(.fallback)
                guard !recognised, depth < 4, reader.flags(of: id).contains(.directory) else { return classification.category }
                var largest: NodeID?
                var largestSize: Int64 = 0
                for child in reader.childIDs(of: id) where !reader.isRemoved(child) {
                    let childSize = reader.size(of: child, mode: sizeMode)
                    if childSize > largestSize {
                        largest = child
                        largestSize = childSize
                    }
                }
                let resolved = largest.map { resolvedCategory($0, depth: depth + 1) } ?? classification.category
                memo[id] = resolved
                return resolved
            }

            var tiles: [MapTile] = []
            var otherSize: Int64 = 0
            var otherMembers: [NodeID] = []
            for row in rows {
                let size = row.size(for: sizeMode)
                guard size > 0 else { continue }
                if tiles.count >= maximumTiles {
                    otherSize += size
                    otherMembers.append(row.id)
                    continue
                }
                var inner: [MapTile.Inner] = []
                var displayCategory = row.compactClassification.category
                if row.kind.isContainer {
                    inner = reader.childIDs(of: row.id)
                        .filter { !reader.isRemoved($0) }
                        .map { id in (id, reader.size(of: id, mode: sizeMode)) }
                        .filter { $0.1 > 0 }
                        .sorted { $0.1 > $1.1 }
                        .prefix(maximumInner)
                        .map { id, size in
                            MapTile.Inner(size: size, category: resolvedCategory(id), safety: reader.classification(of: id).safety)
                        }
                    let recognised = row.compactClassification.ruleIndex != 0 && !row.compactClassification.traits.contains(.fallback)
                    if !recognised, !inner.isEmpty {
                        let totals = inner.reduce(into: [FileCategory: Int64]()) { $0[$1.category, default: 0] += $1.size }
                        displayCategory = totals.max { $0.value < $1.value }?.key ?? displayCategory
                    }
                }
                tiles.append(MapTile(
                    identity: .node(row.id), name: row.name, size: size, category: row.compactClassification.category,
                    displayCategory: displayCategory,
                    safety: row.safetyLevel, kind: row.kind, state: row.scanState, flags: row.flags,
                    itemCount: row.kind.isContainer ? row.childCount : row.fileCount, inner: inner
                ))
            }
            if !otherMembers.isEmpty {
                tiles.append(.others(count: otherMembers.count, size: otherSize, members: otherMembers))
            }
            return ExplorerSnapshot(focus: focusNode, breadcrumbs: breadcrumbs, tiles: tiles, rows: rows, revision: revision)
        }
    }
}

extension ExplorerSnapshot {
    mutating func applyEffectiveSafety() {
        for index in tiles.indices {
            if let id = tiles[index].nodeID, let safety = effectiveSafety[id] {
                tiles[index].safety = safety
            }
        }
    }
}

enum ExplorerMode: String, CaseIterable, Identifiable {
    case map
    case list

    var id: String { rawValue }
    var title: String { self == .map ? String(localized: "Map") : String(localized: "List") }
    var symbolName: String { self == .map ? "square.grid.3x3.square" : "list.bullet" }
}

@MainActor
@Observable
final class ExplorerController {
    private(set) var focusID: NodeID = .root
    var selectedID: NodeID?
    var mode: ExplorerMode = .map
    var searchText = "" {
        didSet { searchNeedsRefresh = true }
    }
    /// Category families to emphasise; empty means all.
    var highlightedFamilies: Set<FileCategory> = []
    private(set) var snapshot: ExplorerSnapshot?
    private(set) var searchResults: [FileNode] = []
    private var searchNeedsRefresh = false
    private var safetyTask: Task<Void, Never>?
    private let classifier: ClassificationEngine
    private let inventory: any ApplicationInventory
    /// Community-knowledge phase, replaced when the active pack or the user's feedback changes.
    var refiner: (any ClassificationRefiner)?
    private var builder: NodeContextBuilder { NodeContextBuilder(classifier: classifier, refiner: refiner) }

    init(classifier: ClassificationEngine, inventory: any ApplicationInventory) {
        self.classifier = classifier
        self.inventory = inventory
    }

    func reset() {
        focusID = .root
        selectedID = nil
        snapshot = nil
        searchText = ""
        searchResults = []
    }

    func refresh(tree: ScanTree?, sizeMode: SizeMode, revision: Int) {
        guard let tree else {
            snapshot = nil
            return
        }
        if tree.read({ !$0.contains(focusID) || $0.isRemoved(focusID) }) {
            focusID = .root
        }
        let previous = snapshot
        var fresh = ExplorerSnapshot.make(tree: tree, focus: focusID, sizeMode: sizeMode, revision: revision)
        if let previous, previous.focus.id == fresh?.focus.id {
            // Keep already computed stage 2 safety until the background pass replaces it.
            fresh?.effectiveSafety = previous.effectiveSafety
            fresh?.applyEffectiveSafety()
        }
        snapshot = fresh
        computeEffectiveSafety(tree: tree, isScanning: !tree.isComplete)
        if let selectedID, tree.read({ !$0.contains(selectedID) || $0.isRemoved(selectedID) }) {
            self.selectedID = nil
        }
        if searchNeedsRefresh || !searchText.isEmpty {
            searchNeedsRefresh = false
            searchResults = searchText.count >= 2 ? tree.search(searchText, limit: 200) : []
        }
    }

    /// Explains visible items off the main thread so the map and list show the same safety as the inspector.
    private func computeEffectiveSafety(tree: ScanTree, isScanning: Bool) {
        safetyTask?.cancel()
        guard let snapshot else { return }
        let limit = isScanning ? 200 : 1_000
        let ids = Array(Set(snapshot.tiles.compactMap(\.nodeID) + snapshot.rows.prefix(limit).map(\.id)))
        let focus = snapshot.focus.id
        let revision = snapshot.revision
        let builder = builder
        let inventory = inventory
        safetyTask = Task { [weak self] in
            let computed = await Task.detached(priority: .utility) { () -> [NodeID: SafetyLevel] in
                var result: [NodeID: SafetyLevel] = [:]
                for id in ids {
                    if Task.isCancelled { break }
                    if let safety = builder.explain(id, in: tree, inventory: inventory)?.safetyLevel {
                        result[id] = safety
                    }
                }
                return result
            }.value
            guard !Task.isCancelled, let self, var current = self.snapshot,
                  current.focus.id == focus, current.revision == revision else { return }
            current.effectiveSafety = computed
            current.applyEffectiveSafety()
            self.snapshot = current
        }
    }

    func drill(into id: NodeID, tree: ScanTree?, sizeMode: SizeMode, revision: Int) {
        guard let tree, let node = tree.node(id), node.kind.isContainer else { return }
        focusID = id
        selectedID = nil
        refresh(tree: tree, sizeMode: sizeMode, revision: revision)
    }

    func goUp(tree: ScanTree?, sizeMode: SizeMode, revision: Int) {
        guard let tree, let parent = tree.node(focusID)?.parentID else { return }
        let previous = focusID
        focusID = parent
        selectedID = previous
        refresh(tree: tree, sizeMode: sizeMode, revision: revision)
    }

    /// Shows a node in context: focuses its parent folder and selects it.
    func reveal(_ id: NodeID, tree: ScanTree?, sizeMode: SizeMode, revision: Int) {
        guard let tree, let node = tree.node(id) else { return }
        focusID = node.parentID ?? .root
        selectedID = id
        refresh(tree: tree, sizeMode: sizeMode, revision: revision)
    }

    func isEmphasised(_ category: FileCategory) -> Bool {
        highlightedFamilies.isEmpty || highlightedFamilies.contains(category.family)
    }
}

/// Details for the selected node: explanation, evidence, metadata and related items.
@MainActor
@Observable
final class InspectorController {
    private(set) var node: FileNode?
    private(set) var classification: ClassificationResult?
    private(set) var metadata: DeepMetadata?
    private(set) var claimRoot: FileNode?
    private(set) var related: [FileNode] = []
    private(set) var isLoading = false
    private var loadTask: Task<Void, Never>?
    private var loadedKey: String?

    private let classifier: ClassificationEngine
    private let inventory: any ApplicationInventory
    private let metadataCollector: MetadataCollector
    /// Community-knowledge phase, replaced when the active pack or the user's feedback changes.
    var refiner: (any ClassificationRefiner)?
    private var builder: NodeContextBuilder { NodeContextBuilder(classifier: classifier, refiner: refiner) }

    init(classifier: ClassificationEngine, inventory: any ApplicationInventory, metadata: MetadataCollector) {
        self.classifier = classifier
        self.inventory = inventory
        metadataCollector = metadata
    }

    func load(nodeID: NodeID?, tree: ScanTree?, revision: Int) {
        guard let nodeID, let tree, let node = tree.node(nodeID) else {
            clear()
            return
        }
        let key = "\(ObjectIdentifier(tree).hashValue)-\(nodeID.rawValue)-\(revision)"
        guard key != loadedKey else { return }
        let sameNode = self.node?.id == nodeID && self.node?.path == node.path
        loadedKey = key
        self.node = node
        if !sameNode {
            classification = nil
            metadata = nil
            related = []
            claimRoot = nil
        }
        isLoading = true
        loadTask?.cancel()
        let builder = builder
        let inventory = inventory
        let collector = metadataCollector
        loadTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> (ClassificationResult?, DeepMetadata?, FileNode?, [FileNode]) in
                let deep = node.isSmallItemsGroup ? nil : collector.deepMetadata(for: node.url)
                let explained = builder.explain(nodeID, in: tree, inventory: inventory, deepMetadata: deep)
                var claim: FileNode?
                if node.compactClassification.traits.contains(.inherited),
                   let path = builder.context(for: nodeID, in: tree)?.inheritedFromPath,
                   let claimID = tree.nodeID(forPath: path) {
                    claim = tree.node(claimID)
                }
                let related: [FileNode] = tree.read { reader in
                    guard let parent = reader.parent(of: nodeID), node.compactClassification.ruleIndex != 0 else { return [] }
                    return reader.childIDs(of: parent)
                        .filter { $0 != nodeID && !reader.isRemoved($0) && reader.classification(of: $0).ruleIndex == node.compactClassification.ruleIndex }
                        .sorted { reader.allocatedSize(of: $0) > reader.allocatedSize(of: $1) }
                        .prefix(6)
                        .compactMap { reader.fileNode($0) }
                }
                return (explained, deep, claim, related)
            }.value
            guard !Task.isCancelled, let self, self.node?.id == nodeID else { return }
            self.classification = result.0
            self.metadata = result.1
            self.claimRoot = result.2
            self.related = result.3
            self.isLoading = false
        }
    }

    func clear() {
        loadTask?.cancel()
        loadedKey = nil
        node = nil
        classification = nil
        metadata = nil
        related = []
        claimRoot = nil
        isLoading = false
    }

    /// Builds a cleanup candidate for an arbitrary node (for "Add to review" from the explorer).
    func candidate(for nodeID: NodeID, tree: ScanTree) -> CleanupCandidate? {
        guard let node = tree.node(nodeID), !node.isSmallItemsGroup, node.depth > 0,
              let result = builder.explain(nodeID, in: tree, inventory: inventory) else { return nil }
        let group: SuggestionGroup
        if result.category.family == .developerArtifacts && result.safetyLevel <= .reviewRequired {
            group = .developerArtifacts
        } else {
            switch result.safetyLevel {
            case .safe, .lowRisk: group = .safeCleanup
            case .reviewRequired: group = .reviewRecommended
            case .unknown: group = .unknownItems
            case .highRisk, .protected: group = .largeButImportant
            }
        }
        return CleanupCandidate(
            nodeID: nodeID, url: node.url, name: node.name, kind: node.kind, allocatedBytes: node.allocatedByteSize ?? node.byteSize,
            logicalBytes: node.byteSize, classification: result, group: group, modifiedAt: node.newestModifiedAt ?? node.modifiedAt,
            accessedAt: node.accessedAt, appearsActivelyUsed: result.appearsActivelyUsed
        )
    }
}
