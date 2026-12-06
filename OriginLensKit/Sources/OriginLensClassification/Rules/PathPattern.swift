import Foundation
import OriginLensCore

/// A case-insensitive, component-wise glob.
///
/// Syntax:
/// - `~/Library/Caches/*` — anchored at the home folder
/// - `/Applications/*.app` — anchored at the file-system root
/// - `**/node_modules` — anywhere
/// - `*` matches one component, `**` matches zero or more, `prefix*` / `*suffix` match within a component.
public struct PathPattern: Sendable, Hashable, CustomStringConvertible {
    public enum Anchor: Sendable, Hashable {
        case home
        case root
    }

    public enum Segment: Sendable, Hashable {
        case literal(String)
        case wildcard
        case globstar
        case prefix(String)
        case suffix(String)

        func matches(_ component: String) -> Bool {
            guard component != PathPattern.childSentinel else { return true }
            return switch self {
            case .literal(let value): component == value
            case .wildcard: true
            case .globstar: true
            case .prefix(let value): component.hasPrefix(value)
            case .suffix(let value): component.hasSuffix(value)
            }
        }
    }

    public let anchor: Anchor
    public let segments: [Segment]
    public let source: String

    public init(_ pattern: String) {
        source = pattern
        var body = Substring(pattern)
        if body.hasPrefix("~/") {
            anchor = .home
            body = body.dropFirst(2)
        } else if body == "~" {
            anchor = .home
            body = ""
        } else {
            anchor = .root
            if body.hasPrefix("/") { body = body.dropFirst() }
        }
        segments = body.split(separator: "/", omittingEmptySubsequences: true).map { raw in
            let part = raw.lowercased()
            if part == "**" { return .globstar }
            if part == "*" { return .wildcard }
            if part.count > 1 && part.hasPrefix("*") && !part.dropFirst().contains("*") { return .suffix(String(part.dropFirst())) }
            if part.count > 1 && part.hasSuffix("*") && !part.dropLast().contains("*") { return .prefix(String(part.dropLast())) }
            return .literal(part)
        }
    }

    public var description: String { source }

    /// Placeholder component that matches any segment. File names can never contain NUL.
    static let childSentinel = "\u{0}"

    /// Whether some direct child of the directory with these components could match the pattern.
    public func couldMatchChild(ofComponents components: [String], homeComponentCount: Int?) -> Bool {
        matches(components: components + [Self.childSentinel], homeComponentCount: homeComponentCount)
    }

    /// The literal final component, used to index rules by name.
    public var finalLiteral: String? {
        if case .literal(let value)? = segments.last { return value }
        return nil
    }

    /// Matches lower-cased components. `homeComponentCount` is the number of leading components that
    /// form the home folder, or `nil` when the path is outside the home folder.
    public func matches(components: [String], homeComponentCount: Int?) -> Bool {
        switch anchor {
        case .home:
            guard let count = homeComponentCount else { return false }
            return Self.match(segments[...], components[count...])
        case .root:
            return Self.match(segments[...], components[...])
        }
    }

    static func match(_ segments: ArraySlice<Segment>, _ components: ArraySlice<String>) -> Bool {
        guard let first = segments.first else { return components.isEmpty }
        if case .globstar = first {
            let rest = segments.dropFirst()
            if rest.isEmpty { return true }
            var remaining = components
            while true {
                if match(rest, remaining) { return true }
                guard !remaining.isEmpty else { return false }
                remaining = remaining.dropFirst()
            }
        }
        guard let component = components.first, first.matches(component) else { return false }
        return match(segments.dropFirst(), components.dropFirst())
    }
}
