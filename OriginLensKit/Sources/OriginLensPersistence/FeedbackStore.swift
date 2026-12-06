import Foundation
import OriginLensCore

/// Stores classification feedback in a JSON file inside the app's Application Support folder.
///
/// This is the only place feedback is kept. Nothing is uploaded: sharing means the user exports a
/// redacted copy themselves (see `FeedbackExport`). Entries hold generic patterns, never real paths.
public actor JSONFileFeedbackRepository: FeedbackRepository {
    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("OriginLens", isDirectory: true).appendingPathComponent("feedback.json")
    }

    /// Feedback is a small, local signal; older entries are dropped rather than growing without limit.
    public static let maximumEntries = 500

    private let url: URL
    private var cache: [ClassificationFeedback]?

    public init(url: URL = JSONFileFeedbackRepository.defaultURL()) {
        self.url = url
    }

    public func all() async -> [ClassificationFeedback] {
        if let cache { return cache }
        guard let data = try? Data(contentsOf: url) else {
            cache = []
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = (try? decoder.decode([ClassificationFeedback].self, from: data)) ?? []
        cache = loaded
        return loaded
    }

    public func record(_ feedback: ClassificationFeedback) async throws {
        var items = await all()
        // One verdict per pattern and rule: a newer opinion replaces the older one.
        items.removeAll { $0.genericPattern == feedback.genericPattern && $0.ruleIdentifier == feedback.ruleIdentifier }
        items.append(feedback)
        if items.count > Self.maximumEntries {
            items.removeFirst(items.count - Self.maximumEntries)
        }
        try write(items)
    }

    public func delete(id: UUID) async throws {
        var items = await all()
        items.removeAll { $0.id == id }
        try write(items)
    }

    public func deleteAll() async throws {
        try write([])
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func write(_ items: [ClassificationFeedback]) throws {
        cache = items
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(items).write(to: url, options: [.atomic])
    }
}
