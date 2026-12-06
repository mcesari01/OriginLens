import Darwin
import OriginLensClassification
import OriginLensCore
@testable import OriginLensScanner
import OriginLensTestSupport
import XCTest

/// A disk that exists only in memory, laid out like a Mac's startup disk: a System volume whose firmlinks lead
/// into a Data volume, the Data volume's own mount point, and other volumes mounted further down.
///
/// It behaves like `getattrlistbulk`: a listing shows a firmlink or a mount point as the folder it covers, on the
/// device of the folder being listed, with `SF_FIRMLINK` or the mount status set; only opening it shows where it
/// leads. As on a real Mac, the System and Data volumes share one device number.
struct VirtualDisk: FileEnumerator {
    enum Link {
        case none
        case firmlink
        case mountPoint
        /// Mounted after its parent was listed, so the listing does not say so.
        case unannouncedMountPoint
    }

    struct Folder: Sendable {
        var identity: FileSystemIdentity
        var entries: [RawEntry] = []
    }

    private(set) var folders: [String: Folder] = [:]
    private var nextIdentifier: UInt64 = 0x0FFF_FFF0_0000_1000
    /// Show where each folder leads while listing its parent, as `lstat` does: firmlinks are resolved and only
    /// volume roots are flagged.
    var resolvesWhileListing = false

    mutating func folder(_ path: String, device: Int32, inode: UInt64, via link: Link = .none) {
        folders[path] = Folder(identity: FileSystemIdentity(device: device, fileIdentifier: inode))
        guard path != "/" else { return }
        let parent = (path as NSString).deletingLastPathComponent
        guard let parentDevice = folders[parent]?.identity.device else { return XCTFail("No folder \(parent)") }
        var entry = RawEntry(name: (path as NSString).lastPathComponent, type: .directory, fileIdentifier: inode, device: device)
        if link != .none {
            nextIdentifier += 1
            entry.device = parentDevice
            entry.fileIdentifier = nextIdentifier
        }
        if link == .firmlink { entry.bsdFlags = UInt32(SF_FIRMLINK) }
        if link == .mountPoint { entry.isMountPoint = true }
        folders[parent]?.entries.append(entry)
    }

    /// A cloud folder whose contents are not on this Mac. It has no listing: opening it would fail.
    mutating func onlineOnlyFolder(_ path: String) {
        let parent = (path as NSString).deletingLastPathComponent
        guard let device = folders[parent]?.identity.device else { return XCTFail("No folder \(parent)") }
        nextIdentifier += 1
        folders[parent]?.entries.append(RawEntry(
            name: (path as NSString).lastPathComponent, type: .directory, fileIdentifier: nextIdentifier, device: device,
            bsdFlags: UInt32(SF_DATALESS)
        ))
    }

    mutating func file(_ path: String, size: Int64) {
        let parent = (path as NSString).deletingLastPathComponent
        guard let device = folders[parent]?.identity.device else { return XCTFail("No folder \(parent)") }
        nextIdentifier += 1
        folders[parent]?.entries.append(RawEntry(
            name: (path as NSString).lastPathComponent, type: .file, fileIdentifier: nextIdentifier, device: device,
            logicalSize: size, allocatedSize: size
        ))
    }

    func listDirectory(atPath path: String, expected: FileSystemIdentity?, _ body: (RawEntry) -> Void) throws(ListingError) -> FileSystemIdentity {
        guard let folder = folders[path] else { throw .notFound }
        try ListingError.verify(folder.identity, expected: expected)
        for var entry in folder.entries {
            if resolvesWhileListing, entry.type == .directory, let destination = folders[PathUtilities.appending(entry.name, to: path)] {
                entry.device = destination.identity.device
                entry.fileIdentifier = destination.identity.fileIdentifier
                entry.bsdFlags = 0
            }
            body(entry)
        }
        return folder.identity
    }
}

final class VolumeBoundaryTests: XCTestCase {
    /// The System and Data volumes of the startup disk: one device number.
    static let startupDisk: Int32 = 1
    static let virtualMemory: Int32 = 3
    static let external: Int32 = 4
    static let megabyte: Int64 = 1_048_576

    /// `/` on the System volume. `/Users`, `/Volumes` and `/usr/local` are firmlinks into the Data volume, which is
    /// also mounted at `/System/Volumes/Data`; virtual memory and an external disk are other volumes.
    static func startupLayout() -> VirtualDisk {
        var disk = VirtualDisk()
        disk.folder("/", device: startupDisk, inode: 2)
        disk.folder("/System", device: startupDisk, inode: 0x0FFF_FFF0_0000_0017)
        disk.file("/System/kernel", size: 1 * megabyte)
        disk.folder("/System/Volumes", device: startupDisk, inode: 0x0FFF_FFF0_0000_0100)
        disk.folder("/System/Volumes/Data", device: startupDisk, inode: 0x0FFF_FFF0_0000_0002, via: .mountPoint)
        disk.folder("/System/Volumes/VM", device: virtualMemory, inode: 2, via: .mountPoint)
        disk.file("/System/Volumes/VM/swapfile0", size: 64 * megabyte)
        disk.folder("/Users", device: startupDisk, inode: 0x4807, via: .firmlink)
        disk.folder("/Users/me", device: startupDisk, inode: 0x5000)
        disk.file("/Users/me/notes.bin", size: 4 * megabyte)
        disk.folder("/Volumes", device: startupDisk, inode: 0x4811, via: .firmlink)
        disk.folder("/Volumes/External", device: external, inode: 2, via: .mountPoint)
        disk.file("/Volumes/External/movie.mov", size: 32 * megabyte)
        disk.folder("/usr", device: startupDisk, inode: 0x0FFF_FFF0_000B_1B0D)
        disk.folder("/usr/local", device: startupDisk, inode: 0x1C73C40, via: .firmlink)
        disk.file("/usr/local/tool", size: 3 * megabyte)
        return disk
    }

    func scan(
        _ disk: VirtualDisk, crossesVolumes: Bool = false, alreadyCounted: String? = StartupDisk.dataMountPath
    ) async -> (ScanTree, IssueCollector) {
        let home = URL(fileURLWithPath: "/Users/me")
        let classifier = ClassificationEngine.forFixture(home: home)
        var scope = ScanScope(kind: .startupDisk, rootURL: URL(fileURLWithPath: "/"))
        scope.crossesVolumes = crossesVolumes
        let configuration = ScanConfiguration(scope: scope, homeDirectory: home, maximumConcurrency: 2, alreadyCountedMountPath: alreadyCounted)
        let tree = ScanTree(rootURL: scope.rootURL)
        let issues = IssueCollector()
        let engine = ScanEngine(tree: tree, classifier: classifier, configuration: configuration, enumerator: disk, issues: issues)
        let root = ScanWorkItem(
            nodeID: .root, path: "/", location: classifier.location(for: "/"), kind: .directory, classification: .unclassified,
            inherited: nil, inheritedFromPath: nil, parentMarkers: [], identity: disk.folders["/"]?.identity
        )
        await engine.run(from: [root])
        return (tree, issues)
    }

    func node(_ tree: ScanTree, _ path: String) -> FileNode? {
        tree.nodeID(forPath: path).flatMap { tree.node($0) }
    }

    func assertWholeDiskScan(_ tree: ScanTree, _ issues: IssueCollector, file: StaticString = #filePath, line: UInt = #line) {
        // The kernel on the System volume plus what the firmlinks lead to: nothing twice, no other volume.
        XCTAssertEqual(tree.summary().allocatedBytes, 8 * Self.megabyte, file: file, line: line)
        XCTAssertNotNil(node(tree, "/Users/me/notes.bin"), "Firmlinked folders are scanned", file: file, line: line)
        XCTAssertNotNil(node(tree, "/usr/local/tool"), file: file, line: line)
        XCTAssertEqual(node(tree, "/Users")?.scanState, .complete, file: file, line: line)

        for path in ["/System/Volumes/Data", "/System/Volumes/VM", "/Volumes/External"] {
            XCTAssertEqual(node(tree, path)?.scanState, .skipped, path, file: file, line: line)
            XCTAssertEqual(node(tree, path)?.flags.contains(.mountPoint), true, path, file: file, line: line)
        }

        let counts = issues.countsByKind
        XCTAssertEqual(counts["alreadyCounted"], 1, file: file, line: line)
        XCTAssertEqual(counts["mountPointSkipped"], 2, file: file, line: line)
        XCTAssertNil(counts["notFound"], "A firmlink is not a folder that disappeared: \(issues.sampledIssues)", file: file, line: line)
        XCTAssertEqual(issues.problemCount, 0, "Volume boundaries are informational", file: file, line: line)
        XCTAssertEqual(issues.sampledIssues.first { $0.kind == .alreadyCounted }?.path, "/System/Volumes/Data", file: file, line: line)
    }

    /// The bulk enumerator's view, which the app uses.
    func testTheWholeDiskFollowsFirmlinksAndCountsTheDataVolumeOnce() async {
        let (tree, issues) = await scan(Self.startupLayout())
        assertWholeDiskScan(tree, issues)
    }

    func testTheSameDecisionsWhenTheListingResolvesEachFolder() async {
        var disk = Self.startupLayout()
        disk.resolvesWhileListing = true
        let (tree, issues) = await scan(disk)
        assertWholeDiskScan(tree, issues)
    }

    func testCrossingVolumesStillCountsTheDataVolumeOnce() async {
        let (tree, issues) = await scan(Self.startupLayout(), crossesVolumes: true)
        XCTAssertEqual(tree.summary().allocatedBytes, (1 + 4 + 3 + 64 + 32) * Self.megabyte)
        XCTAssertEqual(node(tree, "/System/Volumes/Data")?.scanState, .skipped)
        XCTAssertEqual(issues.countsByKind["alreadyCounted"], 1)
        XCTAssertNil(issues.countsByKind["mountPointSkipped"])
    }

    /// Scanning only part of the System volume never reaches all of the Data volume through firmlinks, so its
    /// mount point is an ordinary other volume there.
    func testOutsideAWholeDiskScanTheDataMountIsAnotherVolume() async {
        let (tree, issues) = await scan(Self.startupLayout(), alreadyCounted: nil)
        XCTAssertEqual(tree.summary().allocatedBytes, 8 * Self.megabyte, "Firmlinks are followed anywhere on the System volume")
        XCTAssertEqual(issues.countsByKind["mountPointSkipped"], 3)
        XCTAssertNil(issues.countsByKind["alreadyCounted"])
    }

    /// A volume mounted after its parent was listed is found when the folder is opened.
    func testAMountPointTheListingMissedIsStillAVolumeBoundary() async {
        var disk = Self.startupLayout()
        disk.folder("/Volumes/Late", device: 5, inode: 2, via: .unannouncedMountPoint)
        disk.file("/Volumes/Late/data.bin", size: 16 * Self.megabyte)
        let (tree, issues) = await scan(disk)
        XCTAssertEqual(node(tree, "/Volumes/Late")?.scanState, .skipped)
        XCTAssertEqual(node(tree, "/Volumes/Late")?.flags.contains(.mountPoint), true)
        XCTAssertEqual(issues.countsByKind["mountPointSkipped"], 3)
        XCTAssertNil(issues.countsByKind["notFound"])

        let (crossing, _) = await scan(disk, crossesVolumes: true)
        XCTAssertNotNil(node(crossing, "/Volumes/Late/data.bin"))
    }

    /// Opening an online-only folder makes the cloud provider fetch its contents list, and times out when the
    /// provider is not running; it holds nothing locally, so it is recorded and left closed.
    func testOnlineOnlyCloudFoldersAreNotOpened() async {
        var disk = Self.startupLayout()
        disk.folder("/Users/me/Cloud", device: Self.startupDisk, inode: 0x5100)
        disk.onlineOnlyFolder("/Users/me/Cloud/Projects")
        let (tree, issues) = await scan(disk)
        let folder = node(tree, "/Users/me/Cloud/Projects")
        XCTAssertEqual(folder?.scanState, .skipped)
        XCTAssertEqual(folder?.flags.contains(.dataless), true)
        XCTAssertEqual(issues.countsByKind["onlineOnly"], 1)
        XCTAssertNil(issues.countsByKind["notFound"], "The folder was never opened")
        XCTAssertEqual(issues.problemCount, 0, "Not a read error: nothing is wrong with the disk")
    }

    func testCrossingDecisions() {
        let home = URL(fileURLWithPath: "/Users/me")
        var scope = ScanScope(kind: .startupDisk, rootURL: URL(fileURLWithPath: "/"))
        var configuration = ScanConfiguration(scope: scope, homeDirectory: home, alreadyCountedMountPath: StartupDisk.dataMountPath)
        XCTAssertEqual(configuration.crossing(into: "/System/Volumes/Data"), .alreadyCounted)
        XCTAssertEqual(configuration.crossing(into: "/System/Volumes/VM"), .skip)
        scope.crossesVolumes = true
        configuration = ScanConfiguration(scope: scope, homeDirectory: home, alreadyCountedMountPath: StartupDisk.dataMountPath)
        XCTAssertEqual(configuration.crossing(into: "/Volumes/External"), .enter)
        XCTAssertEqual(configuration.crossing(into: "/System/Volumes/Data"), .alreadyCounted)
    }

    // MARK: This Mac's startup disk

    /// On a Mac, `/usr` is on the read-only System volume, and `/usr/local`, `/usr/libexec/cups` and
    /// `/usr/share/snmp` are firmlinks into the Data volume. Each of them used to be reported as a folder that
    /// "disappeared during the scan", which is how a scan of the whole disk stopped at the System volume.
    func testFirmlinksOnThisMacAreFollowed() async throws {
        guard StartupDisk.dataMountReachedThroughFirmlinks(fromRoot: "/") != nil else {
            throw XCTSkip("This Mac has no separate System and Data volume")
        }
        XCTAssertNil(StartupDisk.dataMountReachedThroughFirmlinks(fromRoot: "/usr"), "Only a scan of / reaches the whole Data volume")

        let classifier = ClassificationEngine(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
        let coordinator = ScanCoordinator(repository: InMemoryScanSessionRepository(), classifier: classifier)
        let run = try await coordinator.prepare(scope: ScanScope(kind: .custom, rootURL: URL(fileURLWithPath: "/usr")))
        let result = await run.execute()
        XCTAssertEqual(result.session.state, .completed)
        XCTAssertNil(result.session.summary.issueCounts["notFound"], "\(result.issues.filter { $0.kind == .notFound }.map(\.path))")

        let firmlinks = ["/usr/local", "/usr/libexec/cups", "/usr/share/snmp"].filter {
            StartupDisk.mountPoint(of: $0) == StartupDisk.dataMountPath
        }
        XCTAssertFalse(firmlinks.isEmpty, "Expected at least one firmlink below /usr")
        for path in firmlinks {
            let state = run.tree.nodeID(forPath: path).flatMap { run.tree.node($0) }?.scanState
            XCTAssertTrue(state == .complete || state == .inaccessible, "\(path) was not scanned: \(String(describing: state))")
        }
    }

    /// Scans all of `/`. Slow, so it runs only when asked: `ORIGINLENS_SCAN_WHOLE_DISK=1 swift test --filter testWholeStartupDisk`.
    func testWholeStartupDisk() async throws {
        guard ProcessInfo.processInfo.environment["ORIGINLENS_SCAN_WHOLE_DISK"] == "1" else {
            throw XCTSkip("Set ORIGINLENS_SCAN_WHOLE_DISK=1 to scan the whole startup disk")
        }
        let classifier = ClassificationEngine(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
        let coordinator = ScanCoordinator(repository: InMemoryScanSessionRepository(), classifier: classifier)
        let run = try await coordinator.prepare(scope: ScanScope(kind: .startupDisk, rootURL: URL(fileURLWithPath: "/")))
        let started = Date()
        let result = await run.execute()
        let summary = result.session.summary
        let used = result.session.volume?.usedCapacity ?? 0
        print("""
        Whole startup disk: \(summary.allocatedBytes.formatted(.byteCount(style: .file))) scanned of \
        \(used.formatted(.byteCount(style: .file))) used, \(summary.fileCount) files in \
        \(Int(Date().timeIntervalSince(started))) s. Issues: \(summary.issueCounts)
        """)
        XCTAssertEqual(result.session.state, .completed)
        XCTAssertEqual(summary.issueCounts["alreadyCounted"], 1)
        XCTAssertEqual(result.issues.first { $0.kind == .alreadyCounted }?.path, StartupDisk.dataMountPath)
        for firmlink in ["/Users", "/Applications", "/Library", "/private", "/usr/local"] {
            XCTAssertFalse(result.issues.contains { $0.path == firmlink && $0.kind == .notFound }, firmlink)
        }
        var data = statfs()
        XCTAssertEqual(statfs(StartupDisk.dataMountPath, &data), 0)
        let dataUsed = Int64(data.f_blocks - data.f_bfree) * Int64(data.f_bsize)
        XCTAssertGreaterThan(summary.allocatedBytes, dataUsed / 2, "Most of the Data volume is reached through the firmlinks")
        if used > 0 { XCTAssertLessThanOrEqual(summary.allocatedBytes, used) }
    }
}
