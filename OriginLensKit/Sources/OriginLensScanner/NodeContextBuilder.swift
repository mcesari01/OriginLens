import Foundation
import OriginLensClassification
import OriginLensCore

/// Rebuilds classification contexts for nodes of a scan tree (for explanations, suggestions and rescans).
public struct NodeContextBuilder: Sendable {
    public let classifier: ClassificationEngine
    /// Optional community-knowledge phase that runs after the deterministic rules.
    /// Its output always goes through `SafetyGuard.constrainRefinement`.
    public let refiner: (any ClassificationRefiner)?

    public init(classifier: ClassificationEngine, refiner: (any ClassificationRefiner)? = nil) {
        self.classifier = classifier
        self.refiner = refiner
    }

    public struct WorkContext: Sendable {
        public var path: String
        public var kind: NodeKind
        public var classification: CompactClassification
        public var inherited: CompactClassification?
        public var inheritedFromPath: String?
        public var parentMarkers: ProjectMarkers
    }

    /// Context needed to (re)list a directory node.
    public func workContext(for id: NodeID, in tree: ScanTree) -> WorkContext? {
        tree.read { reader in
            guard reader.contains(id), !reader.isRemoved(id) else { return nil }
            let flags = reader.flags(of: id)
            guard flags.contains(.directory) else { return nil }
            let chain = reader.ancestorIDs(of: id)
            let (inherited, inheritedFrom) = inheritance(along: chain.dropLast(), reader: reader)
            let parentMarkers = reader.parent(of: id).map { reader.markers(of: $0) } ?? []
            return WorkContext(
                path: reader.path(of: id), kind: flags.kind, classification: reader.classification(of: id),
                inherited: inherited, inheritedFromPath: inheritedFrom, parentMarkers: parentMarkers
            )
        }
    }

    /// Full classification context for a node, used by stage 2 explanations.
    public func context(for id: NodeID, reader: ScanTree.ScanTreeReader) -> ClassificationContext? {
        guard reader.contains(id) else { return nil }
        let flags = reader.flags(of: id)
        let path = reader.path(of: id)
        let chain = reader.ancestorIDs(of: id)
        let (inherited, inheritedFrom) = inheritance(along: chain.dropLast(), reader: reader)
        let kind = flags.kind
        let isListedDirectory = flags.contains(.directory) && reader.state(of: id) != .pending
        var name = reader.name(of: id)
        if kind == .smallItems { name = (path as NSString).lastPathComponent }
        return ClassificationContext(
            location: classifier.location(for: path),
            name: name,
            kind: kind == .smallItems ? .directory : kind,
            flags: flags,
            logicalSize: reader.logicalSize(of: id),
            allocatedSize: reader.allocatedSize(of: id),
            modified: reader.modified(of: id),
            newestModified: flags.contains(.directory) || kind == .smallItems ? reader.newestModified(of: id) : nil,
            accessed: reader.accessed(of: id),
            created: reader.created(of: id),
            fileCount: reader.fileCount(of: id),
            parentMarkers: reader.parent(of: id).map { reader.markers(of: $0) } ?? [],
            ownMarkers: isListedDirectory ? reader.markers(of: id) : nil,
            inherited: inherited,
            inheritedFromPath: inheritedFrom
        )
    }

    public func context(for id: NodeID, in tree: ScanTree) -> ClassificationContext? {
        tree.read { context(for: id, reader: $0) }
    }

    /// Explains a node using its stored stage 1 classification.
    public func explain(_ id: NodeID, in tree: ScanTree, inventory: (any ApplicationInventory)?, deepMetadata: DeepMetadata? = nil, now: Date = Date()) -> ClassificationResult? {
        let snapshot: (ClassificationContext, CompactClassification)? = tree.read { reader in
            guard let nodeContext = self.context(for: id, reader: reader) else { return nil }
            return (nodeContext, reader.classification(of: id))
        }
        guard let snapshot else { return nil }
        var context = snapshot.0
        let compact = snapshot.1
        if let deepMetadata {
            context.bundleIdentifier = deepMetadata.bundleIdentifier
            context.quarantineAgent = deepMetadata.quarantineAgent
            context.downloadSources = deepMetadata.downloadSources
        }
        return explain(context, compact: compact, inventory: inventory, now: now)
    }

    /// Stage 2 for a context that was already built: deterministic rules first, then the knowledge phase.
    public func explain(
        _ context: ClassificationContext,
        compact: CompactClassification? = nil,
        inventory: (any ApplicationInventory)?,
        now: Date = Date()
    ) -> ClassificationResult {
        let baseline = classifier.explain(context, compact: compact, inventory: inventory, now: now)
        guard let refiner else { return baseline }
        let refined = refiner.refine(baseline, context: context, inventory: inventory, now: now)
        let allowCategoryChange = baseline.category == .unknown
            || compact?.traits.contains(.fallback) == true
            || baseline.ruleIdentifier == ClassificationEngine.unknownRuleIdentifier
        return SafetyGuard.constrainRefinement(baseline: baseline, refined: refined, allowCategoryChange: allowCategoryChange)
    }

    /// Inheritance produced by walking ancestors from the root down (the node itself excluded).
    func inheritance(along ancestors: ArraySlice<NodeID>, reader: ScanTree.ScanTreeReader) -> (CompactClassification?, String?) {
        var inherited: CompactClassification?
        var inheritedFrom: String?
        for ancestor in ancestors {
            let classification = reader.classification(of: ancestor)
            if classification.traits.contains(.subtreeRoot) {
                inheritedFrom = reader.path(of: ancestor)
            }
            inherited = ClassificationEngine.inheritance(for: classification, parentInherited: inherited)
        }
        return (inherited, inheritedFrom)
    }
}

/// Recomputes stage 1 classifications for a restored tree (for example after the rule catalog changed).
public enum TreeReclassifier {
    public static func reclassify(_ tree: ScanTree, classifier: ClassificationEngine, now: Date = Date()) {
        struct Pending {
            var id: NodeID
            var classification: CompactClassification
        }
        let updates: [Pending] = tree.read { reader in
            let count = reader.count
            var inheritedByNode = [CompactClassification?](repeating: nil, count: count)
            var inheritedFromByNode = [String?](repeating: nil, count: count)
            var locations = [ClassificationLocation?](repeating: nil, count: count)
            var result: [Pending] = []
            for index in 0..<count {
                let id = NodeID(index)
                let flags = reader.flags(of: id)
                let parent = reader.parent(of: id)
                let parentInherited = parent.flatMap { inheritedByNode[$0.index] }
                let parentInheritedFrom = parent.flatMap { inheritedFromByNode[$0.index] }
                if flags.contains(.smallItems) {
                    if let parentInherited, parentInherited.ruleIndex != reader.classification(of: id).ruleIndex {
                        var inheritedTraits = parentInherited.traits
                        inheritedTraits.insert(.inherited)
                        result.append(Pending(id: id, classification: CompactClassification(
                            ruleIndex: parentInherited.ruleIndex, category: parentInherited.category, safety: parentInherited.safety,
                            confidencePercent: parentInherited.confidencePercent, traits: inheritedTraits
                        )))
                    }
                    continue
                }
                let location: ClassificationLocation
                if let parent, let parentLocation = locations[parent.index] {
                    location = parentLocation.appending(reader.name(of: id), homeComponents: classifier.homeComponents)
                } else {
                    location = classifier.location(for: reader.path(of: id))
                }
                if flags.contains(.directory) { locations[index] = location }
                let context = ClassificationContext(
                    location: location,
                    name: index == 0 ? (reader.path(of: id) as NSString).lastPathComponent : reader.name(of: id),
                    kind: flags.kind,
                    flags: flags,
                    logicalSize: reader.logicalSize(of: id),
                    allocatedSize: reader.allocatedSize(of: id),
                    modified: reader.modified(of: id),
                    newestModified: flags.contains(.directory) ? reader.newestModified(of: id) : nil,
                    parentMarkers: parent.map { reader.markers(of: $0) } ?? [],
                    ownMarkers: flags.contains(.directory) ? reader.markers(of: id) : nil,
                    inherited: parentInherited,
                    inheritedFromPath: parentInheritedFrom
                )
                let classification = classifier.classify(context, now: now)
                if classification != reader.classification(of: id) {
                    result.append(Pending(id: id, classification: classification))
                }
                if flags.contains(.directory) {
                    inheritedByNode[index] = ClassificationEngine.inheritance(for: classification, parentInherited: parentInherited)
                    inheritedFromByNode[index] = classification.traits.contains(.subtreeRoot) ? location.path : parentInheritedFrom
                }
            }
            return result
        }
        for update in updates {
            tree.updateClassification(update.id, update.classification)
        }
    }
}
