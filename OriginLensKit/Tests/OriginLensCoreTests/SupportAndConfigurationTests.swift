import CoreGraphics
@testable import OriginLensCore
import XCTest

final class ReleaseConfigurationTests: XCTestCase {
    func testOnlyHTTPSLinksWithAHostAreAccepted() {
        XCTAssertNotNil(ExternalLinkPolicy.validatedURL(from: "https://example.com/support"))
        XCTAssertNotNil(ExternalLinkPolicy.validatedURL(from: "  https://originlens.app/donate?ref=app  "))
        XCTAssertNil(ExternalLinkPolicy.validatedURL(from: "http://example.com/support"))
        XCTAssertNil(ExternalLinkPolicy.validatedURL(from: "javascript:alert(1)"))
        XCTAssertNil(ExternalLinkPolicy.validatedURL(from: "file:///etc/passwd"))
        XCTAssertNil(ExternalLinkPolicy.validatedURL(from: "originlens://unlock"))
        XCTAssertNil(ExternalLinkPolicy.validatedURL(from: "https://"))
        XCTAssertNil(ExternalLinkPolicy.validatedURL(from: ""))
        XCTAssertNil(ExternalLinkPolicy.validatedURL(from: "https://user:secret@example.com"))
        XCTAssertNil(ExternalLinkPolicy.validatedURL(from: "$(ORIGINLENS_SUPPORT_URL)"), "Unexpanded build settings must be ignored")
    }

    func testConfigurationIsReadFromInfoDictionary() {
        let configuration = ReleaseConfiguration(infoDictionary: [
            "CFBundleName": "OriginLens",
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "7",
            ReleaseConfiguration.InfoKey.supportURL: "https://example.com/support",
            ReleaseConfiguration.InfoKey.privacyURL: "https://originlens.example.org/privacy",
            ReleaseConfiguration.InfoKey.releaseNotesURL: "http://insecure.example.org/releases",
            ReleaseConfiguration.InfoKey.websiteURL: "",
        ])
        XCTAssertEqual(configuration.version, "0.1.0")
        XCTAssertEqual(configuration.build, "7")
        XCTAssertEqual(configuration.supportURL?.absoluteString, "https://example.com/support")
        XCTAssertNotNil(configuration.privacyURL)
        XCTAssertNil(configuration.releaseNotesURL, "Insecure links are dropped")
        XCTAssertNil(configuration.websiteURL)
        XCTAssertEqual(configuration.placeholderLinks, ["supportURL"])
        XCTAssertTrue(configuration.versionDescription.contains("0.1.0"))
    }

    /// A build whose links still point at the reserved `.invalid` domain is unfinished, and the About window
    /// has to say so. A real host — including a free one such as Cloudflare Pages — is not a placeholder.
    func testReservedInvalidHostsCountAsPlaceholders() {
        let configuration = ReleaseConfiguration(infoDictionary: [
            ReleaseConfiguration.InfoKey.supportURL: "https://originlens.invalid/support",
            ReleaseConfiguration.InfoKey.websiteURL: "https://originlens.invalid",
            ReleaseConfiguration.InfoKey.privacyURL: "https://originlens.pages.dev/privacy.html",
        ])
        XCTAssertEqual(Set(configuration.placeholderLinks), ["supportURL", "websiteURL"])
        XCTAssertFalse(ExternalLinkPolicy.isPlaceholder(URL(string: "https://originlens.pages.dev/privacy.html")!))
        XCTAssertTrue(ExternalLinkPolicy.isPlaceholder(URL(string: "https://invalid/support")!))
    }

    func testSupportCopyIsOptionalAndNeverTransactional() {
        let text = [SupportCopy.title, SupportCopy.message, SupportCopy.shortMessage, SupportCopy.footnote].joined(separator: " ").lowercased()
        XCTAssertTrue(text.contains("optional"))
        XCTAssertTrue(text.contains("no locked features"))
        for forbidden in ["buy", "purchase", "subscri", "license", "premium", "pro version", "required fee", "tax"] {
            XCTAssertFalse(text.contains(forbidden), "Support copy must not contain “\(forbidden)”")
        }
    }
}

final class PathUtilitiesTests: XCTestCase {
    func testStandardization() {
        XCTAssertEqual(PathUtilities.standardized("/Users//me/./Library/../Documents/"), "/Users/me/Documents")
        XCTAssertEqual(PathUtilities.standardized("/../.."), "/")
        XCTAssertEqual(PathUtilities.standardized("relative/./x"), "relative/x")
    }

    func testContainmentRespectsComponentBoundaries() {
        XCTAssertTrue(PathUtilities.isPath("/a/b/c", inside: "/a/b"))
        XCTAssertTrue(PathUtilities.isPath("/a/b", inside: "/a/b"))
        XCTAssertTrue(PathUtilities.isPath("/A/B/c", inside: "/a/b"))
        XCTAssertFalse(PathUtilities.isPath("/a/bc", inside: "/a/b"))
        XCTAssertFalse(PathUtilities.isPath("/a", inside: "/a/b"))
        XCTAssertTrue(PathUtilities.isPath("/anything", inside: "/"))
        XCTAssertFalse(PathUtilities.isPath("/a/b", strictlyInside: "/a/b"))
        XCTAssertTrue(PathUtilities.isPath("/a/b/c", strictlyInside: "/a/b"))
        XCTAssertEqual(PathUtilities.relativeComponents(of: "/a/b/c/d", to: "/a/b"), ["c", "d"])
        XCTAssertNil(PathUtilities.relativeComponents(of: "/x", to: "/a"))
    }

    func testFileExtensions() {
        XCTAssertEqual(PathUtilities.fileExtension(of: "Archive.TAR.GZ"), "gz")
        XCTAssertEqual(PathUtilities.fileExtension(of: ".env"), "")
        XCTAssertEqual(PathUtilities.fileExtension(of: "README"), "")
    }

    func testLogRedactionKeepsOnlyLeadingComponents() {
        XCTAssertEqual(
            OriginLensLog.redact("/Users/me/Documents/Clients/Acme/contract.pdf", homeDirectory: "/Users/me"),
            "~/Documents/Clients/…(+2)"
        )
        XCTAssertEqual(OriginLensLog.redact("/Users/me", homeDirectory: "/Users/me"), "~")
        XCTAssertEqual(OriginLensLog.redact("/Volumes/Disk/a/b", homeDirectory: "/Users/me"), "/Volumes/Disk/…(+2)")
    }

    func testAgeFormatting() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000_000)
        XCTAssertEqual(AgeFormatting.days(from: now.addingTimeInterval(-94 * 86_400), to: now), 94)
        XCTAssertEqual(AgeFormatting.describe(from: now.addingTimeInterval(-94 * 86_400), to: now), "3 months")
        XCTAssertEqual(AgeFormatting.describe(from: now.addingTimeInterval(-10 * 86_400), to: now), "10 days")
        XCTAssertEqual(AgeFormatting.days(from: now.addingTimeInterval(3_600), to: now), 0)
    }
}

final class SquarifiedTreemapTests: XCTestCase {
    func testTileAreasAreProportionalAndInsideBounds() {
        let bounds = CGRect(x: 10, y: 20, width: 600, height: 400)
        let weights: [(id: Int, weight: Double)] = [(1, 500), (2, 250), (3, 125), (4, 60), (5, 40), (6, 25), (7, 0)]
        let tiles = SquarifiedTreemap.layout(weights, in: bounds)
        XCTAssertEqual(tiles.count, 6, "Zero weights are omitted")
        let total = weights.reduce(0) { $0 + $1.weight }
        let area = Double(bounds.width * bounds.height)
        for tile in tiles {
            XCTAssertEqual(Double(tile.rect.width * tile.rect.height), tile.weight / total * area, accuracy: area * 0.001)
            XCTAssertTrue(bounds.insetBy(dx: -0.5, dy: -0.5).contains(tile.rect), "\(tile.rect) outside \(bounds)")
        }
        for (index, lhs) in tiles.enumerated() {
            for rhs in tiles[(index + 1)...] {
                let overlap = lhs.rect.intersection(rhs.rect)
                XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 0.5, "Tiles \(lhs.id) and \(rhs.id) overlap")
            }
        }
    }

    func testAspectRatiosStayReasonable() {
        let tiles = SquarifiedTreemap.layout((1...40).map { (id: $0, weight: Double($0)) }, in: CGRect(x: 0, y: 0, width: 800, height: 500))
        let worst = tiles.map { max($0.rect.width / $0.rect.height, $0.rect.height / $0.rect.width) }.max() ?? 0
        XCTAssertLessThan(worst, 8)
    }

    func testTilesTooSmallToClickAreMergedIntoOne() {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 400)
        let items: [(id: Int, weight: Double)] = [(1, 1_000), (2, 500), (3, 250)] + (10..<40).map { (id: $0, weight: 1) }
        let result = SquarifiedTreemap.layout(items, in: bounds, minimumSide: 24, padding: 2.5, mergingInto: 0)
        XCTAssertEqual(Set(result.merged), Set(10..<40), "The thirty tiny items are merged, the large ones are not")
        for tile in result.tiles where tile.id != 0 {
            XCTAssertGreaterThanOrEqual(min(tile.rect.width, tile.rect.height) - 5, 24, "Tile \(tile.id) is still too small")
        }
        let bucket = result.tiles.first { $0.id == 0 }
        XCTAssertEqual(bucket?.weight, 30, "The merged tile weighs what its items weigh together")
        let area = result.tiles.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        XCTAssertEqual(area, Double(bounds.width * bounds.height), accuracy: 1, "Areas stay proportional and fill the map")
    }

    func testAnExistingMergedTileAbsorbsSmallItems() {
        let items: [(id: Int, weight: Double)] = [(1, 1_000), (0, 2)] + (10..<30).map { (id: $0, weight: 0.5) }
        let result = SquarifiedTreemap.layout(items, in: CGRect(x: 0, y: 0, width: 500, height: 300), minimumSide: 24, mergingInto: 0)
        XCTAssertEqual(result.tiles.filter { $0.id == 0 }.count, 1, "One merged tile, not two")
        XCTAssertEqual(result.tiles.first { $0.id == 0 }?.weight, 12)
        XCTAssertFalse(result.merged.contains(1))
    }

    func testNothingIsMergedWhenEveryTileIsLargeEnough() {
        let items: [(id: Int, weight: Double)] = [(1, 40), (2, 30), (3, 20), (4, 10)]
        let result = SquarifiedTreemap.layout(items, in: CGRect(x: 0, y: 0, width: 400, height: 300), minimumSide: 24, mergingInto: 0)
        XCTAssertTrue(result.merged.isEmpty)
        XCTAssertEqual(result.tiles.count, 4)
    }

    func testASingleSmallItemIsNotMergedAlone() {
        let result = SquarifiedTreemap.layout([(id: 1, weight: 1_000), (id: 2, weight: 1)], in: CGRect(x: 0, y: 0, width: 300, height: 300), minimumSide: 24, mergingInto: 0)
        XCTAssertTrue(result.merged.isEmpty, "A merged tile of one item would be just as small")
        XCTAssertEqual(Set(result.tiles.map(\.id)), [1, 2])
    }

    func testDegenerateInputs() {
        XCTAssertTrue(SquarifiedTreemap.layout([(id: 1, weight: 10)], in: .zero).isEmpty)
        XCTAssertTrue(SquarifiedTreemap.layout([(id: 1, weight: .nan)], in: CGRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
        let single = SquarifiedTreemap.layout([(id: 1, weight: 3)], in: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(single.first?.rect, CGRect(x: 0, y: 0, width: 10, height: 10))
    }
}
