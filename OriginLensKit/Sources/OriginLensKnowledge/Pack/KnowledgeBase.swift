import Foundation
import OriginLensClassification
import OriginLensCore

/// An immutable, ready-to-query view of the active knowledge pack.
///
/// Matching is purely local and lexical: an entry matches the item in front of us, or an ancestor
/// that explicitly covers its contents. A folder is never described by what one of its children
/// looks like, so a parent folder can never be called disposable because it contains a cache.
public struct KnowledgeBase: Sendable {
    public struct PatternMatch: Sendable, Hashable {
        public let entry: KnowledgeEntry
        /// Set when the entry matched an ancestor that covers its contents, not the item itself.
        public let ancestorPath: String?
        /// How specific the pattern is: its length plus the number of segments that name something
        /// exactly. `~/Library/Application Support/Code` beats `~/Library/Application Support/*`.
        public let specificity: Int
    }

    struct Indexed: Sendable {
        let entry: KnowledgeEntry
        let pattern: PathPattern

        var specificity: Int {
            pattern.segments.count + pattern.segments.filter {
                if case .literal = $0 { return true }
                return false
            }.count
        }
    }

    public let pack: KnowledgePack
    public let origin: KnowledgePackOrigin
    /// Problems found while validating the pack. Entries with errors are not used.
    public let issues: [KnowledgeValidationIssue]
    private let index: [Indexed]

    /// How far up the tree an entry that covers its contents is looked for.
    static let ancestorSearchDepth = 12

    public init(pack: KnowledgePack, origin: KnowledgePackOrigin, issues: [KnowledgeValidationIssue] = []) {
        self.pack = pack
        self.origin = origin
        self.issues = issues
        let brokenEntries = Set(issues.errors.compactMap(\.entryID))
        index = pack.entries
            .filter { $0.status.isApplicable && !brokenEntries.contains($0.id) }
            .map { Indexed(entry: $0, pattern: PathPattern($0.pattern)) }
    }

    public static let empty = KnowledgeBase(pack: .empty, origin: .none)

    public var isEmpty: Bool { index.isEmpty }
    public var usableEntryCount: Int { index.count }
    public var descriptor: KnowledgePackDescriptor { KnowledgePackDescriptor(pack: pack, origin: origin) }

    public func entry(id: UUID) -> KnowledgeEntry? {
        index.first { $0.entry.id == id }?.entry
    }

    /// Entries that describe this exact item, most specific first.
    public func matches(for context: ClassificationContext) -> [PatternMatch] {
        matches(components: context.components, homeComponentCount: context.homeComponentCount, path: context.path)
    }

    public func matches(components: [String], homeComponentCount: Int?, path: String) -> [PatternMatch] {
        guard !index.isEmpty, !components.isEmpty else { return [] }
        let originalComponents = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var found: [PatternMatch] = []

        for indexed in index {
            if indexed.pattern.matches(components: components, homeComponentCount: homeComponentCount) {
                found.append(PatternMatch(entry: indexed.entry, ancestorPath: nil, specificity: indexed.specificity))
                continue
            }
            guard indexed.entry.appliesToDescendants else { continue }
            // Walk upwards only: a folder is never matched because of something below it.
            let lowest = max(1, components.count - Self.ancestorSearchDepth)
            var length = components.count - 1
            while length >= lowest {
                let prefix = Array(components.prefix(length))
                if let home = homeComponentCount, length < home { break }
                if indexed.pattern.matches(components: prefix, homeComponentCount: homeComponentCount) {
                    let ancestor = "/" + originalComponents.prefix(length).joined(separator: "/")
                    found.append(PatternMatch(entry: indexed.entry, ancestorPath: ancestor, specificity: indexed.specificity))
                    break
                }
                length -= 1
            }
        }

        // The entry that describes this exact item comes first: a specific statement about
        // "the Chrome cache" is more useful than a general one about "the caches folder", even when
        // the general one rests on stronger evidence. Every match is still reported.
        return found.sorted { lhs, rhs in
            if (lhs.ancestorPath == nil) != (rhs.ancestorPath == nil) {
                return lhs.ancestorPath == nil
            }
            if lhs.specificity != rhs.specificity { return lhs.specificity > rhs.specificity }
            if lhs.entry.evidenceTier.priority != rhs.entry.evidenceTier.priority {
                return lhs.entry.evidenceTier.priority < rhs.entry.evidenceTier.priority
            }
            return lhs.entry.confidence > rhs.entry.confidence
        }
    }
}
