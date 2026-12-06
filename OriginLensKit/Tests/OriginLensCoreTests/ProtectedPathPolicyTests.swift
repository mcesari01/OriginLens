@testable import OriginLensCore
import XCTest

final class ProtectedPathPolicyTests: XCTestCase {
    let policy = ProtectedPathPolicy(homeDirectory: URL(fileURLWithPath: "/Users/tester"))

    func assertProtected(_ path: String, _ reason: ProtectionReason, file: StaticString = #filePath, line: UInt = #line) {
        let verdict = policy.evaluate(path: path)
        XCTAssertEqual(verdict?.floor, .protected, "\(path) should be protected", file: file, line: line)
        XCTAssertEqual(verdict?.reason, reason, file: file, line: line)
        XCTAssertTrue(policy.isHardProtected(path: path), file: file, line: line)
    }

    func testSystemLocationsAreProtected() {
        for path in ["/System/Library/Kernels/kernel", "/private/etc/hosts", "/usr/bin/swift", "/bin/sh", "/sbin/mount", "/var/log/system.log", "/Library/Caches/com.apple.x", "/etc/passwd", "/opt/homebrew"] {
            assertProtected(path, .systemLocation)
        }
        assertProtected("/", .volumeRoot)
    }

    func testProtectionIsCaseInsensitiveAndLexical() {
        assertProtected("/SYSTEM/library", .systemLocation)
        assertProtected("/Users/tester/Documents/../../../System/x", .systemLocation)
        XCTAssertNil(policy.evaluate(path: "/Systematic/file"))
    }

    func testHomeAndStructuralFoldersAreProtectedButTheirContentsAreNot() {
        assertProtected("/Users/tester", .homeDirectory)
        assertProtected("/Users/tester/Library/Caches", .structuralFolder)
        assertProtected("/Users/tester/Downloads", .structuralFolder)
        assertProtected("/Users/tester/.Trash", .structuralFolder)
        XCTAssertNil(policy.evaluate(path: "/Users/tester/Library/Caches/com.apple.Safari"))
        XCTAssertEqual(policy.evaluate(path: "/Users/tester/Library/Caches")?.category, .caches)
        XCTAssertEqual(policy.evaluate(path: "/Users/tester/.Trash")?.category, .trash)
        XCTAssertEqual(policy.evaluate(path: "/Users/tester/Pictures")?.category, .userData)
        XCTAssertNil(policy.evaluate(path: "/Users/tester/Downloads/installer.dmg"))
    }

    func testCredentialsAndKeychainsAreProtectedEverywhere() {
        assertProtected("/Users/tester/Library/Keychains/login.keychain-db", .keychain)
        assertProtected("/Users/tester/.ssh", .credentials)
        assertProtected("/Users/tester/.ssh/config", .credentials)
        assertProtected("/Users/tester/.aws/credentials", .credentials)
        assertProtected("/Users/tester/Projects/app/.env", .credentials)
        assertProtected("/Users/tester/Projects/app/.env.production", .credentials)
        assertProtected("/Volumes/Backup/keys/server.pem", .credentials)
        assertProtected("/Users/tester/Downloads/id_rsa", .credentials)
        XCTAssertNil(policy.evaluate(path: "/Users/tester/Projects/app/.env.example"))
        XCTAssertTrue(ProtectedPathPolicy.looksLikeCredentials(name: "cert.P12"))
        XCTAssertFalse(ProtectedPathPolicy.looksLikeCredentials(name: "photo.jpg"))
    }

    func testSettingsPersonalDataAndCloudFoldersHaveHighRiskFloor() {
        XCTAssertEqual(policy.evaluate(path: "/Users/tester/Library/Preferences/com.example.plist")?.floor, .highRisk)
        XCTAssertEqual(policy.evaluate(path: "/Users/tester/Library/Mail/V10")?.reason, .personalAppData)
        XCTAssertEqual(policy.evaluate(path: "/Users/tester/Library/Messages/chat.db")?.floor, .highRisk)
        XCTAssertEqual(policy.evaluate(path: "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs/a")?.reason, .cloudSynced)
        XCTAssertEqual(policy.evaluate(path: "/Users/tester/Library/CloudStorage/Dropbox/x")?.floor, .highRisk)
    }

    func testOtherUsersVolumesAndSystemAppsAreProtected() {
        assertProtected("/Users/someone-else/Documents/a.txt", .otherUsers)
        assertProtected("/Users", .structuralFolder)
        assertProtected("/Volumes/External", .volumeRoot)
        XCTAssertNil(policy.evaluate(path: "/Volumes/External/Movies/a.mov"))
        assertProtected("/Applications/Safari.app", .systemApplication)
        XCTAssertNil(policy.evaluate(path: "/Applications/Example.app"))
        XCTAssertNil(policy.evaluate(path: "/Users/Shared/file.txt"))
    }

    func testEveryReasonHasAnExplanation() {
        for reason in ProtectionReason.allCases {
            XCTAssertFalse(ProtectedPathPolicy.explanation(for: reason).isEmpty)
        }
        XCTAssertEqual(
            ProtectedPathPolicy.explanation(for: .systemLocation),
            "This item is inside a protected macOS system location and will not be offered for deletion."
        )
    }
}
