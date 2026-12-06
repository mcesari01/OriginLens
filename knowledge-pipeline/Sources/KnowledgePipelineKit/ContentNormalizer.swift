import CryptoKit
import Foundation

/// SHA-256 helpers (kept in one place so identifiers and content hashes stay consistent).
public enum SHA256Digest {
    public static func bytes(of text: String) -> [UInt8] {
        Array(SHA256.hash(data: Data(text.utf8)))
    }

    public static func hex(of text: String) -> String {
        bytes(of: text).map { String(format: "%02x", $0) }.joined()
    }
}

/// Normalizes the text curators write, and checks that summaries stay short and original.
///
/// The pipeline never stores the text of a source. Summaries are written by hand; these checks are
/// there to catch an accidental copy-and-paste before it reaches a pack.
public enum ContentNormalizer {
    /// Summaries longer than this are refused: the app ships facts, not passages.
    public static let maximumStatementLength = 400
    /// A quoted run longer than this looks like an excerpt rather than a summary.
    public static let maximumQuotedWords = 12

    public static func normalize(_ text: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        let squeezed = collapsed.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return squeezed.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Flags text that reads like a copied passage rather than an original summary.
    public static func check(statement: String, subject: String, stage: String = "claim") -> [PipelineIssue] {
        var issues: [PipelineIssue] = []
        let normalized = normalize(statement)
        if normalized.isEmpty {
            issues.append(.error(stage, subject, "the statement is empty"))
        }
        if normalized.count > maximumStatementLength {
            issues.append(.error(
                stage, subject,
                "the statement is \(normalized.count) characters; summaries are limited to \(maximumStatementLength) so they stay original"
            ))
        }
        for quoted in quotedRuns(in: normalized) {
            let words = quoted.split(separator: " ").count
            if words > maximumQuotedWords {
                issues.append(.error(stage, subject, "a quoted passage of \(words) words was found; write the fact in your own words"))
            }
        }
        if normalized.contains("http://") || normalized.contains("https://") {
            issues.append(.warning(stage, subject, "statements should describe facts; put links in the source registry instead"))
        }
        return issues
    }

    static func quotedRuns(in text: String) -> [String] {
        var runs: [String] = []
        var current: String?
        for character in text {
            if character == "\"" || character == "“" || character == "”" {
                if let open = current {
                    runs.append(open)
                    current = nil
                } else {
                    current = ""
                }
            } else if current != nil {
                current?.append(character)
            }
        }
        return runs
    }

    /// Helper for `knowledge-pipeline extract`: splits a locally saved document into candidate
    /// sentences that mention words a curator usually cares about. It never stores the document.
    public static func candidateSentences(in document: String, keywords: [String] = defaultKeywords) -> [String] {
        let stripped = stripMarkup(document)
        let sentences = stripped
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .map { normalize($0) }
            .filter { $0.count > 30 && $0.count < 400 }
        return sentences.filter { sentence in
            let lower = sentence.lowercased()
            return keywords.contains { lower.contains($0) }
        }
    }

    public static let defaultKeywords = [
        "cache", "caches", "temporary", "regenerate", "recreated", "rebuild", "delete", "remove",
        "safe", "stored", "storage", "directory", "folder", "preferences", "settings", "backup",
    ]

    static func stripMarkup(_ text: String) -> String {
        var result = ""
        var insideTag = false
        for character in text {
            if character == "<" { insideTag = true; continue }
            if character == ">" { insideTag = false; result.append(" "); continue }
            if !insideTag { result.append(character) }
        }
        return result
    }
}

/// Canonical URLs, used to tell independent sources apart and to find duplicates.
public enum URLNormalizer {
    public static func host(of url: URL) -> String {
        var host = (url.host ?? "").lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// Host plus path, without tracking parameters, fragments or a trailing slash. Stack Exchange
    /// answer links and Reddit comment links collapse onto the discussion they belong to.
    public static func canonical(_ url: URL) -> String {
        var path = url.path.lowercased()
        let currentHost = host(of: url)

        if currentHost.hasSuffix("stackexchange.com") || currentHost == "stackoverflow.com" || currentHost == "superuser.com"
            || currentHost == "askubuntu.com" || currentHost == "serverfault.com" {
            let parts = path.split(separator: "/").map(String.init)
            if parts.count >= 2, parts[0] == "questions" || parts[0] == "q" || parts[0] == "a" {
                path = "/questions/" + parts[1]
            }
        }
        if currentHost.hasSuffix("reddit.com") {
            let parts = path.split(separator: "/").map(String.init)
            if let index = parts.firstIndex(of: "comments"), parts.count > index + 1 {
                path = "/comments/" + parts[index + 1]
            }
        }
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return currentHost + path
    }
}
