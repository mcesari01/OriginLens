import Foundation

/// Lexical path helpers. OriginLens reasons about paths lexically (never resolving symbolic links)
/// so that scope checks cannot be escaped through links.
public enum PathUtilities {
    /// Removes duplicate and trailing slashes and resolves `.` / `..` lexically.
    public static func standardized(_ path: String) -> String {
        guard !path.isEmpty else { return path }
        let isAbsolute = path.hasPrefix("/")
        var stack: [Substring] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".": continue
            case "..":
                if !stack.isEmpty { stack.removeLast() }
            default: stack.append(component)
            }
        }
        let joined = stack.joined(separator: "/")
        return isAbsolute ? "/" + joined : joined
    }

    /// `true` when `path` equals `ancestor` or lies below it. Comparison is case-insensitive because
    /// the default APFS volume format is case-insensitive; over-matching is the conservative choice.
    public static func isPath(_ path: String, inside ancestor: String) -> Bool {
        let ancestor = ancestor == "/" ? "" : ancestor
        guard path.count >= ancestor.count else { return false }
        if path.count == ancestor.count {
            return path.caseInsensitiveCompare(ancestor) == .orderedSame
        }
        let boundary = path.index(path.startIndex, offsetBy: ancestor.count)
        guard path[boundary] == "/" else { return false }
        return path[..<boundary].caseInsensitiveCompare(ancestor) == .orderedSame
    }

    /// `true` when `path` lies strictly below `ancestor`.
    public static func isPath(_ path: String, strictlyInside ancestor: String) -> Bool {
        isPath(path, inside: ancestor) && path.caseInsensitiveCompare(ancestor) != .orderedSame
    }

    /// Components of `path` below `base`, or `nil` if `path` is not inside `base`.
    public static func relativeComponents(of path: String, to base: String) -> [String]? {
        guard isPath(path, inside: base) else { return nil }
        let offset = base == "/" ? 0 : base.count
        return path.dropFirst(offset).split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    /// Lower-cased file extension of a name (without the dot). Hidden files like `.env` have no extension.
    public static func fileExtension(of name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return name[name.index(after: dot)...].lowercased()
    }

    /// Joins a parent path and a child name.
    public static func appending(_ name: String, to parent: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }
}
