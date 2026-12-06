import Foundation
import OriginLensCore
import os

/// Computes the sizes a node contributes, counting data shared by hard links only once.
public final class SizeCalculator: @unchecked Sendable {
    private let lock = NSLock()
    private var seenLinkedFiles = Set<FileSystemIdentity>()

    public init() {}

    public struct Contribution: Sendable, Equatable {
        public var logical: Int64
        public var allocated: Int64
        public var isHardLinked: Bool
        /// Another link to the same data was already counted.
        public var isAdditionalLink: Bool
    }

    public func contribution(of entry: RawEntry) -> Contribution {
        guard entry.type == .file, entry.linkCount > 1 else {
            return Contribution(logical: entry.logicalSize, allocated: entry.allocatedSize, isHardLinked: false, isAdditionalLink: false)
        }
        let identity = FileSystemIdentity(device: entry.device, fileIdentifier: entry.fileIdentifier)
        lock.lock()
        let isFirst = seenLinkedFiles.insert(identity).inserted
        lock.unlock()
        return Contribution(
            logical: isFirst ? entry.logicalSize : 0,
            allocated: isFirst ? entry.allocatedSize : 0,
            isHardLinked: true,
            isAdditionalLink: !isFirst
        )
    }
}

/// Aggregates scan problems: every occurrence is counted, but only a bounded sample of paths is kept
/// per kind so a folder with a million unreadable files cannot exhaust memory or overwhelm the UI.
public final class IssueCollector: @unchecked Sendable {
    public let samplesPerKind: Int
    private let lock = NSLock()
    private var counts: [ScanIssue.Kind: Int] = [:]
    private var samples: [ScanIssue.Kind: [ScanIssue]] = [:]

    public init(samplesPerKind: Int = 250) {
        self.samplesPerKind = samplesPerKind
    }

    public func record(_ kind: ScanIssue.Kind, path: String, detail: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        counts[kind, default: 0] += 1
        if samples[kind, default: []].count < samplesPerKind {
            samples[kind, default: []].append(ScanIssue(kind: kind, path: path, detail: detail))
        }
    }

    public func seed(_ issues: [ScanIssue], counts existing: [String: Int]) {
        lock.lock()
        defer { lock.unlock() }
        for issue in issues where samples[issue.kind, default: []].count < samplesPerKind {
            samples[issue.kind, default: []].append(issue)
        }
        for (raw, count) in existing {
            if let kind = ScanIssue.Kind(rawValue: raw) { counts[kind, default: 0] += count }
        }
    }

    public var sampledIssues: [ScanIssue] {
        lock.lock()
        defer { lock.unlock() }
        return ScanIssue.Kind.allCases.flatMap { samples[$0] ?? [] }
    }

    public var countsByKind: [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) })
    }

    /// Occurrences that may make results incomplete (informational notes excluded).
    public var problemCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return counts.reduce(0) { $0 + ($1.key.isInformational ? 0 : $1.value) }
    }
}

/// LIFO work queue shared by scanner threads. Depth-first order keeps memory bounded and locality high.
final class ScanWorkQueue<Item: Sendable>: @unchecked Sendable {
    private let condition = NSCondition()
    private var stack: [Item] = []
    private var active = 0
    private var closed = false

    func push(_ items: [Item]) {
        guard !items.isEmpty else { return }
        condition.lock()
        stack.append(contentsOf: items)
        condition.broadcast()
        condition.unlock()
    }

    /// Blocks until work is available. Returns `nil` once all work is finished or the queue was closed.
    func pop() -> Item? {
        condition.lock()
        defer { condition.unlock() }
        while stack.isEmpty && active > 0 && !closed {
            condition.wait()
        }
        if closed || stack.isEmpty {
            condition.broadcast()
            return nil
        }
        active += 1
        return stack.removeLast()
    }

    func finishItem() {
        condition.lock()
        active -= 1
        if active == 0 || !stack.isEmpty {
            condition.broadcast()
        }
        condition.unlock()
    }

    func close() {
        condition.lock()
        closed = true
        stack.removeAll()
        condition.broadcast()
        condition.unlock()
    }
}

/// A thread-safe box for simple values.
final class LockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        storage = value
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }

    @discardableResult
    func mutate<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}
