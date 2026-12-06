import OriginLensCore
@testable import OriginLensScanner
import OriginLensTestSupport
import XCTest

final class FileEnumeratorTests: XCTestCase {
    var fixture: FixtureBuilder!

    override func setUpWithError() throws {
        fixture = try FixtureBuilder(name: "Enumerator")
    }

    override func tearDown() {
        fixture.remove()
        fixture = nil
    }

    func list(_ enumerator: any FileEnumerator, _ relative: String) throws -> [String: RawEntry] {
        var entries: [String: RawEntry] = [:]
        try enumerator.listDirectory(atPath: fixture.path(relative), expected: nil) { entries[$0.name] = $0 }
        return entries
    }

    func testBulkAndFoundationEnumeratorsAgree() throws {
        let modified = FixtureBuilder.daysAgo(12)
        try fixture.file("dir/a.bin", size: 70_000, modified: modified)
        try fixture.file("dir/.hidden", size: 10)
        try fixture.file("dir/sparse.img", size: 50_000_000, sparse: true)
        try fixture.file("dir/Ünïcødé 名前.txt", size: 1)
        try fixture.directory("dir/sub")
        try fixture.directory("dir/Bundle.app/Contents")
        try fixture.symbolicLink("dir/link", destination: "/etc")
        try fixture.hardLink("dir/b.bin", to: "dir/a.bin")

        let bulk = try list(BulkFileEnumerator(), "dir")
        let foundation = try list(FoundationFileEnumerator(), "dir")
        XCTAssertEqual(Set(bulk.keys), Set(foundation.keys))
        XCTAssertEqual(bulk.count, 8)
        for (name, entry) in bulk {
            let other = try XCTUnwrap(foundation[name])
            XCTAssertEqual(entry.type, other.type, name)
            XCTAssertEqual(entry.fileIdentifier, other.fileIdentifier, name)
            XCTAssertEqual(entry.logicalSize, other.logicalSize, name)
            XCTAssertEqual(entry.allocatedSize, other.allocatedSize, name)
            XCTAssertEqual(entry.linkCount, other.linkCount, name)
            XCTAssertEqual(entry.device, other.device, name)
            XCTAssertEqual(entry.modified, other.modified, accuracy: 0.001, name)
        }
        XCTAssertEqual(bulk["a.bin"]?.linkCount, 2)
        XCTAssertEqual(bulk["a.bin"]?.modified ?? 0, modified.timeIntervalSinceReferenceDate, accuracy: 1)
        XCTAssertEqual(bulk["link"]?.type, .symbolicLink)
        XCTAssertEqual(bulk["sub"]?.type, .directory)
        XCTAssertTrue(bulk[".hidden"]?.isHidden ?? false)
        XCTAssertEqual(bulk["sparse.img"]?.logicalSize, 50_000_000)
        XCTAssertLessThan(bulk["sparse.img"]?.allocatedSize ?? .max, 1_000_000, "Sparse files allocate far less than their logical size")
    }

    func testSmallBufferStillListsLargeDirectories() throws {
        for index in 0..<600 {
            try fixture.file("many/file-\(index)-with-a-reasonably-long-name.txt")
        }
        var count = 0
        try BulkFileEnumerator(bufferSize: 2_048).listDirectory(atPath: fixture.path("many"), expected: nil) { _ in count += 1 }
        XCTAssertEqual(count, 600)
    }

    func testSymbolicLinksAreNeverFollowed() throws {
        try fixture.directory("real")
        try fixture.file("real/inside.txt", size: 5)
        try fixture.symbolicLink("alias", destination: fixture.path("real"))
        for enumerator in [BulkFileEnumerator(), FoundationFileEnumerator()] as [any FileEnumerator] {
            XCTAssertThrowsError(try enumerator.listDirectory(atPath: fixture.path("alias"), expected: nil) { _ in }) { error in
                XCTAssertEqual(error as? ListingError, .symbolicLink)
            }
        }
    }

    func testIdentityMismatchIsDetected() throws {
        try fixture.directory("one")
        try fixture.directory("two")
        let other = try XCTUnwrap(lstatEntry(atPath: fixture.path("two")))
        let expected = FileSystemIdentity(device: other.device, fileIdentifier: other.fileIdentifier)
        XCTAssertThrowsError(try BulkFileEnumerator().listDirectory(atPath: fixture.path("one"), expected: expected) { _ in }) { error in
            XCTAssertEqual(error as? ListingError, .identityChanged)
        }
    }

    /// A folder that leads onto another device is reported with what was opened, and nothing is listed.
    func testAnotherVolumeIsReportedWithWhatWasOpened() throws {
        try fixture.file("one/file.txt", size: 1)
        let actual = try XCTUnwrap(lstatEntry(atPath: fixture.path("one")))
        let opened = FileSystemIdentity(device: actual.device, fileIdentifier: actual.fileIdentifier)
        let discovered = FileSystemIdentity(device: actual.device &+ 1, fileIdentifier: 99)
        for enumerator in [BulkFileEnumerator(), FoundationFileEnumerator()] as [any FileEnumerator] {
            var listed = 0
            XCTAssertThrowsError(try enumerator.listDirectory(atPath: fixture.path("one"), expected: discovered) { _ in listed += 1 }) { error in
                XCTAssertEqual(error as? ListingError, .otherVolume(opened))
            }
            XCTAssertEqual(listed, 0)
        }
    }

    func testPermissionAndMissingErrorsAreClassified() throws {
        try fixture.file("locked/secret.txt", size: 1)
        try fixture.makeUnreadable("locked")
        XCTAssertThrowsError(try BulkFileEnumerator().listDirectory(atPath: fixture.path("locked"), expected: nil) { _ in }) { error in
            XCTAssertEqual(error as? ListingError, .permissionDenied)
            XCTAssertEqual((error as? ListingError)?.issueKind, .permissionDenied)
        }
        XCTAssertThrowsError(try BulkFileEnumerator().listDirectory(atPath: fixture.path("missing"), expected: nil) { _ in }) { error in
            XCTAssertEqual(error as? ListingError, .notFound)
        }
        try fixture.file("plain.txt")
        XCTAssertThrowsError(try BulkFileEnumerator().listDirectory(atPath: fixture.path("plain.txt"), expected: nil) { _ in }) { error in
            XCTAssertEqual(error as? ListingError, .notADirectory)
        }
    }

    func testPackageDetection() {
        XCTAssertTrue(PackageDetector.isPackage(directoryName: "Example.app"))
        XCTAssertTrue(PackageDetector.isPackage(directoryName: "Project.xcodeproj"))
        XCTAssertTrue(PackageDetector.isPackage(directoryName: "Photos Library.photoslibrary"))
        XCTAssertFalse(PackageDetector.isPackage(directoryName: "node_modules"))
        XCTAssertFalse(PackageDetector.isPackage(directoryName: ".git"))
        XCTAssertFalse(PackageDetector.isPackage(directoryName: "Folder.with.dots"))
    }

    func testSizeCalculatorCountsHardLinksOnce() {
        let calculator = SizeCalculator()
        let entry = RawEntry(name: "a", type: .file, fileIdentifier: 42, device: 1, linkCount: 3, logicalSize: 100, allocatedSize: 4_096)
        XCTAssertEqual(calculator.contribution(of: entry).allocated, 4_096)
        let second = calculator.contribution(of: entry)
        XCTAssertEqual(second.allocated, 0)
        XCTAssertTrue(second.isAdditionalLink)
        let single = RawEntry(name: "b", type: .file, fileIdentifier: 43, device: 1, linkCount: 1, logicalSize: 10, allocatedSize: 10)
        XCTAssertEqual(calculator.contribution(of: single).allocated, 10)
        XCTAssertEqual(calculator.contribution(of: single).allocated, 10, "Single-link files are never deduplicated")
    }

    func testIssueCollectorCountsEverythingButSamplesBounded() {
        let collector = IssueCollector(samplesPerKind: 3)
        for index in 0..<10 {
            collector.record(.permissionDenied, path: "/x/\(index)")
        }
        collector.record(.symbolicLinkNotFollowed, path: "/link")
        XCTAssertEqual(collector.countsByKind["permissionDenied"], 10)
        XCTAssertEqual(collector.sampledIssues.filter { $0.kind == .permissionDenied }.count, 3)
        XCTAssertEqual(collector.problemCount, 10, "Informational notes are not problems")
    }
}
