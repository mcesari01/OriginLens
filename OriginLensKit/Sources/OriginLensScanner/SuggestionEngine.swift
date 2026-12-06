import Foundation
import OriginLensClassification
import OriginLensCore

public struct SuggestionOptions: Sendable, Hashable {
    /// Items smaller than this are not suggested.
    public var minimumSize: Int64
    /// High-risk items at least this big appear under "Large but Important".
    public var largeImportantThreshold: Int64
    public var unknownFileThreshold: Int64
    public var unknownDirectoryThreshold: Int64
    public var maximumCandidates: Int

    public init(
        minimumSize: Int64 = 1_048_576,
        largeImportantThreshold: Int64 = 1_073_741_824,
        unknownFileThreshold: Int64 = 104_857_600,
        unknownDirectoryThreshold: Int64 = 1_073_741_824,
        maximumCandidates: Int = 2_000
    ) {
        self.minimumSize = minimumSize
        self.largeImportantThreshold = largeImportantThreshold
        self.unknownFileThreshold = unknownFileThreshold
        self.unknownDirectoryThreshold = unknownDirectoryThreshold
        self.maximumCandidates = maximumCandidates
    }
}

/// Finds cleanup candidates in a scan tree and explains each one.
///
/// Candidates are *units* a person would reason about — a cache folder, a `node_modules` folder, an installer —
/// never individual files inside a cache. Protected items are never candidates, and Trash contents are ignored.
public struct SuggestionEngine: Sendable {
    public let builder: NodeContextBuilder
    public let inventory: (any ApplicationInventory)?

    public init(classifier: ClassificationEngine, inventory: (any ApplicationInventory)?, refiner: (any ClassificationRefiner)? = nil) {
        builder = NodeContextBuilder(classifier: classifier, refiner: refiner)
        self.inventory = inventory
    }

    public init(builder: NodeContextBuilder, inventory: (any ApplicationInventory)?) {
        self.builder = builder
        self.inventory = inventory
    }

    enum Hint {
        case cleanup
        case largeImportant
        case unknown
    }

    struct Snapshot {
        var id: NodeID
        var hint: Hint
        var context: ClassificationContext
        var compact: CompactClassification
        var url: URL
        var name: String
        var kind: NodeKind
        var allocated: Int64
        var logical: Int64
        var modified: Date?
        var accessed: Date?
    }

    public func candidates(in tree: ScanTree, options: SuggestionOptions = SuggestionOptions(), now: Date = Date()) -> [CleanupCandidate] {
        let catalog = builder.classifier.catalog
        let snapshots: [Snapshot] = tree.read { reader in
            let count = reader.count
            guard count > 1 else { return [] }

            // Bottom-up: does a folder contain anything a specific rule recognised?
            var hasClassifiedDescendant = [Bool](repeating: false, count: count)
            for index in stride(from: count - 1, to: 0, by: -1) {
                let id = NodeID(index)
                guard !reader.isRemoved(id), let parent = reader.parent(of: id) else { continue }
                let compact = reader.classification(of: id)
                let recognised = compact.ruleIndex != 0 && compact.traits.contains(.directMatch) && !compact.traits.contains(.fallback)
                if recognised || hasClassifiedDescendant[index] {
                    hasClassifiedDescendant[parent.index] = true
                }
            }

            var found: [(NodeID, Hint)] = []
            var stack: [(NodeID, Bool)] = [(.root, false)]
            while let (id, insideImportant) = stack.popLast() {
                guard !reader.isRemoved(id) else { continue }
                let size = reader.allocatedSize(of: id)
                guard size >= options.minimumSize else { continue }
                let flags = reader.flags(of: id)
                let kind = flags.kind
                guard kind != .smallItems, kind != .symbolicLink else { continue }
                let compact = reader.classification(of: id)
                var descend = flags.contains(.directory)
                var childInsideImportant = insideImportant

                if id != .root, compact.safety != .protected {
                    if compact.traits.contains(.directMatch), let rule = catalog.rule(at: compact.ruleIndex) {
                        if rule.category == .trash { continue }
                        if rule.prefersChildrenAsCandidates && flags.contains(.directory) {
                            // Suggest the children (for example each DerivedData project) instead.
                        } else if compact.safety <= .reviewRequired {
                            if rule.action != .ignore { found.append((id, .cleanup)) }
                            if rule.scope != .container { descend = false }
                        } else if compact.safety == .highRisk {
                            if size >= options.largeImportantThreshold && !insideImportant && (!rule.isFallback || kind == .file) {
                                found.append((id, .largeImportant))
                                childInsideImportant = true
                            }
                            if rule.scope == .subtree { descend = false }
                        }
                    } else if compact.ruleIndex == 0 && !compact.traits.contains(.policyFloor) {
                        if kind == .file && size >= options.unknownFileThreshold {
                            found.append((id, .unknown))
                        } else if flags.contains(.directory) && size >= options.unknownDirectoryThreshold && !hasClassifiedDescendant[id.index] {
                            found.append((id, .unknown))
                            descend = false
                        }
                    }
                }
                if descend {
                    for child in reader.childIDs(of: id) {
                        stack.append((child, childInsideImportant))
                    }
                }
            }

            found.sort { reader.allocatedSize(of: $0.0) > reader.allocatedSize(of: $1.0) }
            return found.prefix(options.maximumCandidates).compactMap { id, hint in
                guard let context = builder.context(for: id, reader: reader) else { return nil }
                let flags = reader.flags(of: id)
                return Snapshot(
                    id: id, hint: hint, context: context, compact: reader.classification(of: id),
                    url: URL(fileURLWithPath: reader.path(of: id), isDirectory: flags.contains(.directory)),
                    name: reader.name(of: id), kind: flags.kind, allocated: reader.allocatedSize(of: id),
                    logical: reader.logicalSize(of: id), modified: reader.newestModified(of: id) ?? reader.modified(of: id),
                    accessed: reader.accessed(of: id)
                )
            }
        }

        return snapshots.compactMap { snapshot in
            let result = builder.explain(snapshot.context, compact: snapshot.compact, inventory: inventory, now: now)
            guard let group = Self.group(for: result, hint: snapshot.hint, size: snapshot.allocated, options: options) else { return nil }
            return CleanupCandidate(
                nodeID: snapshot.id, url: snapshot.url, name: snapshot.name, kind: snapshot.kind,
                allocatedBytes: snapshot.allocated, logicalBytes: snapshot.logical, classification: result, group: group,
                modifiedAt: snapshot.modified, accessedAt: snapshot.accessed, appearsActivelyUsed: result.appearsActivelyUsed
            )
        }
    }

    static func group(for result: ClassificationResult, hint: Hint, size: Int64, options: SuggestionOptions) -> SuggestionGroup? {
        guard result.safetyLevel != .protected, result.category != .trash else { return nil }
        switch hint {
        case .unknown:
            return .unknownItems
        case .largeImportant:
            return .largeButImportant
        case .cleanup:
            break
        }
        guard result.recommendedAction != .ignore else { return nil }
        if result.safetyLevel >= .highRisk {
            return size >= options.largeImportantThreshold ? .largeButImportant : nil
        }
        if result.category.family == .developerArtifacts {
            return .developerArtifacts
        }
        switch result.safetyLevel {
        case .safe, .lowRisk: return .safeCleanup
        case .reviewRequired: return .reviewRecommended
        case .unknown: return .unknownItems
        case .highRisk, .protected: return nil
        }
    }

    /// Total bytes of candidates without counting nested selections twice.
    public static func nonOverlappingBytes(of candidates: [CleanupCandidate]) -> Int64 {
        let sorted = candidates.sorted { $0.url.path.count < $1.url.path.count }
        var kept: [String] = []
        var total: Int64 = 0
        for candidate in sorted {
            let path = candidate.url.path
            if kept.contains(where: { PathUtilities.isPath(path, strictlyInside: $0) }) { continue }
            kept.append(path)
            total += candidate.allocatedBytes
        }
        return total
    }
}
