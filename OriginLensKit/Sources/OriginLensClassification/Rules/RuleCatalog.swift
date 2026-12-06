import Foundation
import OriginLensCore

/// An ordered, indexed collection of classification rules.
///
/// Rule indices (1-based position in priority order) are stored compactly in scan trees together with
/// `version`. Bump `version` whenever rules are added, removed or reordered so saved scans are reclassified.
public struct RuleCatalog: Sendable {
    public static let version = 1
    public static let standard = RuleCatalog(rules: StandardRules.all)

    /// Rules sorted by descending priority, then identifier.
    public let rules: [ClassificationRule]
    private let positionByID: [String: Int]
    private let topLevelByName: [String: [Int]]
    private let topLevelByExtension: [String: [Int]]
    private let topLevelGeneric: [Int]
    private let refinementsByRoot: [String: [Int]]

    public init(rules unsorted: [ClassificationRule]) {
        let sorted = unsorted.sorted { lhs, rhs in
            lhs.priority != rhs.priority ? lhs.priority > rhs.priority : lhs.id < rhs.id
        }
        rules = sorted
        var positions: [String: Int] = [:]
        for (position, rule) in sorted.enumerated() {
            precondition(positions[rule.id] == nil, "Duplicate rule identifier \(rule.id)")
            positions[rule.id] = position
        }
        positionByID = positions

        var byName: [String: [Int]] = [:]
        var byExtension: [String: [Int]] = [:]
        var generic: [Int] = []
        var refinements: [String: [Int]] = [:]
        for (position, rule) in sorted.enumerated() {
            if let parent = rule.refines {
                var root = parent
                var guardCount = 0
                while let next = positions[root].map({ sorted[$0].refines }) ?? nil, guardCount < 16 {
                    root = next
                    guardCount += 1
                }
                refinements[root, default: []].append(position)
                continue
            }
            let literals = rule.match.paths.map(\.finalLiteral)
            if !literals.isEmpty, literals.allSatisfy({ $0 != nil }) {
                for literal in Set(literals.compactMap { $0 }) {
                    byName[literal, default: []].append(position)
                }
            } else if !rule.match.extensions.isEmpty {
                for ext in rule.match.extensions {
                    byExtension[ext, default: []].append(position)
                }
            } else {
                generic.append(position)
            }
        }
        topLevelByName = byName
        topLevelByExtension = byExtension
        topLevelGeneric = generic
        refinementsByRoot = refinements
    }

    /// Union of all markers any rule requires the node itself to contain.
    public var ownMarkerBits: ProjectMarkers {
        rules.reduce(into: ProjectMarkers()) { $0.formUnion($1.match.ownMarkers) }
    }

    /// Top-level rules that could match a direct child of `directory`. Computed once per listed folder so
    /// entries only evaluate plausible rules.
    public struct ChildRuleFilter: Sendable {
        let generic: [Int]
    }

    public func childRuleFilter(for directory: ClassificationLocation) -> ChildRuleFilter {
        ChildRuleFilter(generic: topLevelGeneric.filter { rules[$0].couldMatchChild(of: directory) })
    }

    public func rule(at ruleIndex: UInt16) -> ClassificationRule? {
        let position = Int(ruleIndex) - 1
        return rules.indices.contains(position) ? rules[position] : nil
    }

    public func ruleIndex(of identifier: String) -> UInt16? {
        positionByID[identifier].map { UInt16($0 + 1) }
    }

    public func rule(withID identifier: String) -> ClassificationRule? {
        positionByID[identifier].map { rules[$0] }
    }

    /// Identifier of the top-level rule a (possibly refining) rule belongs to.
    public func rootIdentifier(of rule: ClassificationRule) -> String {
        var current = rule
        var guardCount = 0
        while let parent = current.refines, let next = self.rule(withID: parent), guardCount < 16 {
            current = next
            guardCount += 1
        }
        return current.id
    }

    /// First matching top-level rule, in priority order.
    public func firstTopLevelMatch(for context: ClassificationContext, filter: ChildRuleFilter? = nil) -> (index: UInt16, rule: ClassificationRule)? {
        let generic = filter?.generic ?? topLevelGeneric
        let named = topLevelByName[context.location.components.last ?? ""] ?? []
        let byExtension = context.fileExtension.isEmpty ? [] : (topLevelByExtension[context.fileExtension] ?? [])
        // Three-way merge of sorted position lists without allocating.
        var g = 0, n = 0, e = 0
        var previous = -1
        while g < generic.count || n < named.count || e < byExtension.count {
            var position = Int.max
            if g < generic.count { position = generic[g] }
            if n < named.count { position = min(position, named[n]) }
            if e < byExtension.count { position = min(position, byExtension[e]) }
            if g < generic.count && generic[g] == position { g += 1 }
            if n < named.count && named[n] == position { n += 1 }
            if e < byExtension.count && byExtension[e] == position { e += 1 }
            guard position != previous else { continue }
            previous = position
            if rules[position].matches(context) {
                return (UInt16(position + 1), rules[position])
            }
        }
        return nil
    }

    /// First matching refinement below the subtree claimed by `rootRuleID`.
    public func firstRefinementMatch(for context: ClassificationContext, rootRuleID: String) -> (index: UInt16, rule: ClassificationRule)? {
        guard let positions = refinementsByRoot[rootRuleID] else { return nil }
        for position in positions where rules[position].matches(context) {
            return (UInt16(position + 1), rules[position])
        }
        return nil
    }

    /// Markdown table documenting every rule (used for docs/CLASSIFICATION_RULES.md).
    public func markdownReference() -> String {
        var lines = [
            "| Identifier | Priority | Matches | Category | Safety | Confidence | Action | Scope |",
            "| --- | --- | --- | --- | --- | --- | --- | --- |",
        ]
        for rule in rules {
            var matchParts: [String] = rule.match.paths.map { "`\($0.source)`" }
            if !rule.match.extensions.isEmpty {
                matchParts.append("ext: " + rule.match.extensions.sorted().map { ".\($0)" }.joined(separator: " "))
            }
            if !rule.match.parentMarkers.isEmpty {
                matchParts.append("parent has " + rule.match.parentMarkers.titles.joined(separator: " / "))
            }
            if !rule.match.ownMarkers.isEmpty {
                matchParts.append("contains " + rule.match.ownMarkers.titles.joined(separator: " / "))
            }
            if rule.match.minimumSize > 0 {
                matchParts.append("≥ " + ByteFormatting.string(rule.match.minimumSize))
            }
            if let parent = rule.refines {
                matchParts.append("inside `\(parent)`")
            }
            let scope: String
            switch rule.scope {
            case .item: scope = "item"
            case .subtree: scope = "subtree"
            case .container: scope = "container"
            }
            let row = [
                "`\(rule.id)`", "\(rule.priority)", matchParts.joined(separator: "<br>"),
                rule.categoryPath.joined(separator: " › "), rule.safety.title, "\(Int(rule.confidence * 100))%",
                rule.action.title, scope,
            ].map { $0.replacingOccurrences(of: "|", with: "\\|") }
            lines.append("| " + row.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }
}
