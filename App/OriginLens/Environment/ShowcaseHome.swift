#if DEBUG
import AppKit
import Darwin
import Foundation
import OriginLensCore
import OriginLensTestSupport
import UniformTypeIdentifiers

/// A home folder that looks like a developer's Mac after a couple of years of use, for screenshots and demos only
/// (`-OriginLensUITestMode -OriginLensFixture showcase`). Every name, date and file in it is invented.
///
/// It reports about 180 GB in some 170,000 files while costing about 2 GB of disk: a few seed files are written once,
/// and every other file is an APFS clone of one of them (`clonefile`), which reports the seed's full size but shares
/// its storage.
struct ShowcaseHome {
    let home: URL
    let applications: URL

    /// The showcase Mac's disk: a 1 TB MacBook Pro, reported instead of the Mac the screenshots are taken on.
    static let startupDisk = VolumeInfo(
        name: "Macintosh HD", mountPath: "/", totalCapacity: 994_662_584_320, availableCapacity: 402_117_607_424,
        availableForImportantUsage: 431_806_390_272, isInternal: true, fileSystemName: "APFS"
    )

    /// What the showcase Mac has installed, so explanations can name the app that owns a folder.
    static let installedApplications: [String: String] = [
        "com.apple.Safari": "Safari", "com.apple.dt.Xcode": "Xcode", "com.apple.Photos": "Photos",
        "com.apple.mail": "Mail", "com.google.Chrome": "Google Chrome", "com.microsoft.VSCode": "Visual Studio Code",
        "com.jetbrains.intellij": "IntelliJ IDEA", "com.tinyspeck.slackmacgap": "Slack",
        "com.spotify.client": "Spotify", "com.hnc.Discord": "Discord",
    ].merging(Builder.inventedApplications.map { ($0.identifier, $0.name) }) { first, _ in first }

    static func build(in fixture: FixtureBuilder, now: Date = Date()) throws -> ShowcaseHome {
        let builder = try Builder(fixture: fixture, now: now)
        try builder.developer()
        try builder.caches()
        try builder.applicationSupport()
        try builder.mailAndMessages()
        try builder.media()
        try builder.documentsAndDownloads()
        try builder.projects()
        try builder.toolCaches()
        try builder.applications()
        // Creating files touches every folder; the Mac this pretends to be has not reorganised them in weeks.
        // Spotify is playing, so its cache is the one thing changing right now.
        try fixture.setDirectoryModificationDates(
            under: Builder.home, to: FixtureBuilder.daysAgo(38, from: now),
            except: [Builder.home + "/Library/Caches/com.spotify.client", Builder.home + "/Library/Caches/com.spotify.client/Data"]
        )
        return ShowcaseHome(home: fixture.url(Builder.home), applications: fixture.url("Applications"))
    }
}

private final class Builder {
    static let home = "Users/alex"

    enum Seed: Int, CaseIterable {
        case k4 = 4_096
        case k64 = 65_536
        case m1 = 1_048_576
        case m8 = 8_388_608
        case m64 = 67_108_864
        case m256 = 268_435_456
        case m512 = 536_870_912
        case g1 = 1_073_741_824
    }

    let fixture: FixtureBuilder
    let now: Date
    private var seeds: [Seed: String] = [:]
    private var directories = Set<String>()
    private var random = Random(seed: 0x0B1E_C7AB_1E5)

    init(fixture: FixtureBuilder, now: Date) throws {
        self.fixture = fixture
        self.now = now
        for seed in Seed.allCases {
            seeds[seed] = try fixture.file(".seeds/\(seed.rawValue)", size: seed.rawValue).path
        }
    }

    // MARK: Library/Developer

    func developer() throws {
        let derived = "Library/Developer/Xcode/DerivedData"
        for (project, gigabytes, age) in [("Northwind", 8, 6.0), ("WeatherKitDemo", 6, 44.0), ("Tally", 4, 131.0), ("PhotoSorter", 3, 262.0)] {
            let base = "\(derived)/\(project)-\(random.letters(28))"
            let build = "\(base)/Build/Intermediates.noindex/\(project).build/Debug-iphonesimulator/\(project).build"
            try many(600, of: .m1, in: "\(build)/Objects-normal/arm64", age: age...(age + 20)) { index in "\(self.random.swiftName())\(index).o" }
            try many(1_200, of: .k64, in: "\(base)/Index.noindex/DataStore/v5/units", age: age...(age + 20)) { _ in "\(self.random.swiftName()).o-\(self.random.hex(13).uppercased())" }
            try many(150, of: .m8, in: "\(base)/ModuleCache.noindex/\(random.hex(12).uppercased())", age: age...(age + 20)) { index in
                ["Foundation", "SwiftUI", "UIKit", "Combine", "CoreData", "MapKit", "os", "Darwin"][index % 8] + "-\(self.random.hex(12).uppercased()).pcm"
            }
            try clone(.m64, "\(base)/Build/Products/Debug-iphonesimulator/\(project).app/\(project)", age: age)
            try many(gigabytes * 3, of: .m256, in: "\(base)/SourcePackages/repositories", age: age...(age + 30)) { index in
                ["swift-collections", "swift-algorithms", "swift-syntax", "firebase-ios-sdk", "Alamofire", "Kingfisher"][index % 6] + "-\(self.random.hex(8)).pack"
            }
        }
        for (date, project, age) in [("2025-11-03", "Northwind 03-11-25, 10.12", 328.0), ("2026-06-18", "Northwind 18-06-26, 17.40", 101.0)] {
            let archive = "Library/Developer/Xcode/Archives/\(date)/\(project).xcarchive"
            try clone(.k4, "\(archive)/Info.plist", age: age)
            try many(4, of: .m256, in: "\(archive)/Products/Applications/Northwind.app/Frameworks", age: age...age) { index in
                ["FirebaseAnalytics", "Kingfisher", "Alamofire", "RealmSwift"][index] + ".framework"
            }
            try clone(.m256, "\(archive)/dSYMs/Northwind.app.dSYM/Contents/Resources/DWARF/Northwind", age: age)
        }
        for (device, age) in [("iPhone15,2 17.5.1 (21F90) arm64e", 402.0), ("iPhone15,2 18.2 (22C152) arm64e", 218.0)] {
            let symbols = "Library/Developer/Xcode/iOS DeviceSupport/\(device)/Symbols/System/Library"
            try many(3, of: .g1, in: "\(symbols)/Frameworks", age: age...age) { index in ["UIKitCore", "SwiftUI", "WebKit"][index] + ".framework" }
            try many(2, of: .m256, in: "\(symbols)/PrivateFrameworks", age: age...age) { index in ["CoreUI", "MediaToolbox"][index] + ".framework" }
        }
        for _ in 0..<5 {
            let device = "Library/Developer/CoreSimulator/Devices/\(random.uuid())/data"
            try clone(.g1, "\(device)/Library/Caches/com.apple.mobile.installd.staging.dmg", age: random.days(20...200))
            try clone(.m256, "\(device)/Containers/Data/Application/\(random.uuid())/Library/Application Support/default.store", age: random.days(20...200))
        }
    }

    // MARK: Library/Caches

    func caches() throws {
        let chrome = "Library/Caches/Google/Chrome/Default"
        try many(20_000, of: .k64, in: "\(chrome)/Cache/Cache_Data", age: 0.5...40) { index in String(format: "f_%06x", index + 1) }
        try many(1_400, of: .m1, in: "\(chrome)/Cache/Cache_Data", age: 0.5...40) { index in String(format: "f_%06x", 20_001 + index) }
        try many(3_000, of: .k64, in: "\(chrome)/Code Cache/js", age: 1...60) { _ in "\(self.random.hex(16))_0" }
        let bottles = [
            ("node--22.9.0", Seed.m64), ("ffmpeg--7.1", .m64), ("python@3.12--3.12.7", .m64), ("llvm--19.1.2", .m512),
            ("openssl@3--3.4.0", .m8), ("git--2.47.0", .m8), ("imagemagick--7.1.1-39", .m64), ("postgresql@16--16.4", .m64),
            ("rust--1.82.0", .m256), ("go--1.23.2", .m64), ("cmake--3.30.5", .m64), ("gcc--14.2.0", .m256),
            ("opencv--4.10.0", .m64), ("qt--6.7.3", .m256), ("sqlite--3.47.0", .m8), ("wget--1.24.5", .m1),
        ]
        for (name, seed) in bottles {
            try clone(seed, "Library/Caches/Homebrew/downloads/\(random.hex(64))--\(name).arm64_sequoia.bottle.tar.gz", age: random.days(30...160))
        }
        try clone(.m512, "Library/Caches/Homebrew/Cask/docker--4.35.1.dmg", age: 97)
        try many(150, of: .m8, in: "Library/Caches/JetBrains/IntelliJIdea2025.2/caches", age: 2...30) { index in "content\(index).dat" }
        try many(2_000, of: .k64, in: "Library/Caches/JetBrains/IntelliJIdea2025.2/index/stubs", age: 2...30) { index in "stubs.storage.\(index)" }
        try many(400, of: .m1, in: "Library/Caches/pip/http-v2/\(random.hex(1))/\(random.hex(1))", age: 20...300) { _ in "\(self.random.hex(56)).body" }
        try many(40, of: .m8, in: "Library/Caches/pip/wheels/\(random.hex(2))", age: 20...300) { index in
            ["numpy-2.1.2", "pandas-2.2.3", "scipy-1.14.1", "pillow-11.0.0", "lxml-5.3.0"][index % 5] + "-cp312-cp312-macosx_14_0_arm64.whl"
        }
        try many(1_800, of: .m1, in: "Library/Caches/com.spotify.client/Data", age: 0.02...0.3) { _ in "\(self.random.hex(40)).file" }
        try many(4_000, of: .k64, in: "Library/Caches/com.apple.Safari/WebKit/NetworkCache/Version 17/Records/\(random.hex(40).uppercased())/Resource", age: 1...90) { _ in self.random.hex(40).uppercased() }
        try many(60, of: .m8, in: "Library/Caches/CocoaPods/Pods/Release", age: 60...240) { index in
            ["Alamofire", "Kingfisher", "SnapKit", "Firebase", "Realm", "Lottie"][index % 6] + "/\(index)-\(self.random.hex(5)).tar.gz"
        }
        try many(8_000, of: .k64, in: "Library/Caches/Yarn/v6", age: 40...300) { index in "npm-\(["react", "lodash", "typescript", "webpack", "babel-core"][index % 5])-\(self.random.hex(40))-integrity" }
        try many(1_500, of: .k64, in: "Library/Caches/com.tinyspeck.slackmacgap/Cache.db-shm-\(random.hex(4))", age: 3...20) { index in "entry-\(index)" }
    }

    // MARK: Library/Application Support

    func applicationSupport() throws {
        let backup = "Library/Application Support/MobileSync/Backup/00008110-001A2D3E0C38801E"
        try many(3_000, of: .m1, in: backup, age: 12...14) { _ in "\(self.random.hex(2))/\(self.random.hex(40))" }
        try many(700, of: .m8, in: backup, age: 12...14) { _ in "\(self.random.hex(2))/\(self.random.hex(40))" }
        try many(20, of: .m256, in: backup, age: 12...14) { _ in "\(self.random.hex(2))/\(self.random.hex(40))" }
        try clone(.m64, "\(backup)/Manifest.db", age: 12)
        try clone(.k4, "\(backup)/Info.plist", age: 12)
        try clone(.k4, "\(backup)/Status.plist", age: 12)
        // An iPad backup nobody remembers making.
        let oldBackup = "Library/Application Support/MobileSync/Backup/00008027-000A1C2E3E80002E"
        try many(900, of: .m1, in: oldBackup, age: 410...412) { _ in "\(self.random.hex(2))/\(self.random.hex(40))" }
        try many(360, of: .m8, in: oldBackup, age: 410...412) { _ in "\(self.random.hex(2))/\(self.random.hex(40))" }
        try clone(.m64, "\(oldBackup)/Manifest.db", age: 410)
        try clone(.k4, "\(oldBackup)/Info.plist", age: 410)

        let slack = "Library/Application Support/Slack"
        try many(600, of: .m1, in: "\(slack)/Cache/Cache_Data", age: 3...20) { index in String(format: "f_%06x", index + 1) }
        try many(60, of: .m8, in: "\(slack)/Service Worker/CacheStorage/\(random.hex(40))", age: 2...40) { _ in self.random.uuid().lowercased() }
        try many(3, of: .m64, in: "\(slack)/IndexedDB/https_app.slack.com_0.indexeddb.leveldb", age: 3...5) { index in String(format: "%06d.ldb", 4_210 + index) }
        try many(1_500, of: .k64, in: "\(slack)/Code Cache/js", age: 1...30) { _ in "\(self.random.hex(16))_0" }

        let code = "Library/Application Support/Code"
        try clone(.k4, "\(code)/User/settings.json", age: 9)
        try clone(.k4, "\(code)/User/keybindings.json", age: 120)
        try many(30, of: .m8, in: "\(code)/User/workspaceStorage", age: 1...200) { _ in "\(self.random.hex(32))/state.vscdb" }
        try many(2, of: .m64, in: "\(code)/User/globalStorage", age: 1...10) { index in ["state.vscdb", "state.vscdb.backup"][index] }
        try many(300, of: .m1, in: "\(code)/Cache/Cache_Data", age: 1...30) { index in String(format: "f_%06x", index + 1) }
        try many(400, of: .m1, in: "\(code)/CachedData/\(random.hex(40))", age: 5...40) { _ in "\(self.random.hex(12)).code" }

        let profile = "Library/Application Support/Google/Chrome/Default"
        for (name, seed) in [("History", Seed.m64), ("Favicons", .m64), ("Cookies", .m8), ("Web Data", .m8), ("Login Data", .m1), ("Top Sites", .k64)] {
            try clone(seed, "\(profile)/\(name)", age: 0.1)
        }
        try many(400, of: .m1, in: "\(profile)/IndexedDB", age: 1...200) { _ in "https_\(self.random.letters(8)).com_0.indexeddb.blob/\(self.random.hex(2))/\(self.random.hex(8))" }
        try many(50, of: .m8, in: "\(profile)/Service Worker/CacheStorage/\(random.hex(40))", age: 1...90) { _ in self.random.uuid().lowercased() }

        try many(60, of: .m8, in: "Library/Application Support/JetBrains/IntelliJIdea2025.2/plugins", age: 20...200) { index in
            ["kotlin", "gradle-java", "sonarlint", "github-copilot", "rainbow-brackets", "ideavim"][index % 6] + "/lib/\(index).jar"
        }
        try many(80, of: .k4, in: "Library/Application Support/JetBrains/IntelliJIdea2025.2/options", age: 2...200) { index in "option-\(index).xml" }
        try many(1_200, of: .m1, in: "Library/Application Support/Spotify/PersistentCache/Storage", age: 1...100) { _ in "\(self.random.hex(2))/\(self.random.hex(40))" }
        try many(500, of: .m1, in: "Library/Application Support/discord/Cache/Cache_Data", age: 3...30) { index in String(format: "f_%06x", index + 1) }
        try many(800, of: .k64, in: "Library/Application Support/discord/Code Cache/js", age: 1...30) { _ in "\(self.random.hex(16))_0" }
    }

    // MARK: Library/Mail, Messages, Logs

    func mailAndMessages() throws {
        let mailbox = "Library/Mail/V10/\(random.uuid())"
        let boxes = ["INBOX.mbox", "Archive.mbox", "Sent Messages.mbox"].map { "\($0)/\(random.uuid())/Data" }
        try many(15_000, of: .k64, in: mailbox, age: 1...1_400) { index in
            "\(boxes[index % 3])/\(index / 1_000 % 10)/\(index / 100 % 10)/Messages/\(80_000 + index).emlx"
        }
        try many(1_500, of: .m1, in: mailbox, age: 1...1_400) { index in "\(boxes[0])/Attachments/\(90_000 + index / 3)/2/attachment-\(index).pdf" }
        try many(2_500, of: .m1, in: "Library/Messages/Attachments", age: 1...900) { index in "\(self.random.hex(2))/\(String(format: "%02d", index % 16))/\(self.random.uuid())/IMG_\(4_000 + index).HEIC" }
        try clone(.m256, "Library/Messages/chat.db", age: 0.1)
        try many(300, of: .k64, in: "Library/Logs", age: 1...200) { index in ["JetBrains", "Homebrew", "DiagnosticReports", "Slack"][index % 4] + "/log-\(index).log" }
    }

    // MARK: Pictures, Movies, Music

    func media() throws {
        let library = "Pictures/Photos Library.photoslibrary"
        try many(3_800, of: .m8, in: "\(library)/originals", age: 3...1_100) { _ in "\(self.random.hex(1).uppercased())/\(self.random.uuid()).heic" }
        try many(40, of: .m256, in: "\(library)/originals", age: 3...1_100) { _ in "\(self.random.hex(1).uppercased())/\(self.random.uuid()).mov" }
        try many(6, of: .g1, in: "\(library)/originals", age: 60...700) { _ in "\(self.random.hex(1).uppercased())/\(self.random.uuid()).mov" }
        try many(3_850, of: .k64, in: "\(library)/resources/derivatives", age: 3...1_100) { _ in "\(self.random.hex(1).uppercased())/\(self.random.uuid())_1_105_c.jpeg" }
        try clone(.m256, "\(library)/database/Photos.sqlite", age: 0.3)

        try many(6, of: .g1, in: "Movies/Japan trip 2025", age: 280...290) { index in "C\(String(format: "%04d", 118 + index)).MP4" }
        try many(5, of: .g1, in: "Movies/Wedding - Sam & Jordan", age: 500...510) { index in "Ceremony part \(index + 1).mp4" }
        try many(3, of: .m512, in: "Movies/Wedding - Sam & Jordan", age: 500...510) { index in "Speeches \(index + 1).mp4" }
        try many(12, of: .m256, in: "Movies/Screencasts", age: 20...400) { index in "Demo \(index + 1) - Northwind onboarding.mov" }

        let artists = [
            "Lemon Arcade", "Nightfall Radio", "Marta Kessler", "Blue Harbour", "Soft Static", "Ellis & The Moth",
            "Paper Satellites", "June Okafor", "Glasshouse Choir", "North Pier", "Valley Lights", "Hollow Oak",
        ]
        try many(900, of: .m8, in: "Music/Music/Media.localized/Music", age: 200...2_000) { index in
            "\(artists[index % artists.count])/Album \(index % 7 + 1)/\(String(format: "%02d", index % 14 + 1)) Track \(index % 14 + 1).m4a"
        }
    }

    // MARK: Documents, Downloads, Desktop

    func documentsAndDownloads() throws {
        try many(40, of: .m1, in: "Documents/Taxes/2025", age: 150...200) { index in "Receipt \(index + 1).pdf" }
        try many(12, of: .m256, in: "Documents/Work/Proposals", age: 10...300) { index in "Client proposal v\(index + 1).key" }
        try many(60, of: .m8, in: "Documents/Work/Reports", age: 10...400) { index in "Q\(index % 4 + 1) report \(2024 + index / 20).pdf" }
        try many(30, of: .m64, in: "Documents/Thesis/figures", age: 700...800) { index in "figure-\(index + 1).tiff" }
        try many(200, of: .m8, in: "Documents/Scans", age: 30...1_200) { index in "Scan \(index + 1).pdf" }
        try many(6, of: .m512, in: "Documents/Archive", age: 400...900) { index in "Backup \(2019 + index).zip" }
        try clone(.g1, "Documents/VMs/ubuntu-dev.utm/Data/\(random.uuid()).qcow2", age: 75)
        try clone(.k4, "Documents/VMs/ubuntu-dev.utm/config.plist", age: 75)

        for (name, seed, age) in [
            ("Docker.dmg", Seed.m512, 97.0), ("googlechrome.dmg", .m256, 410.0), ("Figma-124.5.5.dmg", .m256, 63.0),
            ("debian-12.9.0-arm64-netinst.iso", .m512, 188.0), ("Blender-4.3.2-macos-arm64.dmg", .m512, 142.0),
            ("android-studio-2025.1.1-mac_arm.dmg", .g1, 120.0), ("zoomusInstallerFull.pkg", .m64, 320.0),
            ("photos-export-2024.zip", .g1, 260.0), ("Screen Recording 2026-08-14 at 10.32.11.mov", .g1, 44.0),
            ("Notion-4.2.0-arm64.dmg", .m256, 55.0), ("VLC-3.0.21-arm64.dmg", .m64, 230.0),
        ] {
            try clone(seed, "Downloads/\(name)", age: age)
        }
        try many(80, of: .m1, in: "Downloads", age: 2...500) { index in ["Invoice", "Boarding pass", "Lease agreement", "Manual", "Statement"][index % 5] + " \(index + 1).pdf" }
        try many(70, of: .m1, in: "Desktop", age: 1...90) { index in "Screenshot 2026-0\(index % 9 + 1)-\(String(format: "%02d", index % 28 + 1)) at 1\(index % 10).\(String(format: "%02d", index % 60)).22.png" }
    }

    // MARK: Projects

    func projects() throws {
        for (project, smallFiles, age) in [("portfolio-site", 30_000, 35.0), ("dashboard-app", 20_000, 150.0)] {
            try clone(.k4, "Projects/\(project)/package.json", age: age)
            try clone(.k4, "Projects/\(project)/src/index.tsx", age: age)
            let modules = ["react", "react-dom", "next", "typescript", "eslint", "@babel/core", "webpack", "lodash", "date-fns", "zod", "@types/node", "postcss"]
            try many(smallFiles, of: .k4, in: "Projects/\(project)/node_modules", age: age...(age + 10)) { index in
                "\(modules[index % modules.count])/\(["dist", "lib", "src", "cjs", "esm"][index / modules.count % 5])/file-\(index).js"
            }
            try many(400, of: .m1, in: "Projects/\(project)/node_modules", age: age...(age + 10)) { index in "\(modules[index % modules.count])/dist/bundle-\(index).js" }
            try many(30, of: .m8, in: "Projects/\(project)/node_modules/@next/swc-darwin-arm64", age: age...age) { index in "next-swc-\(index).darwin-arm64.node" }
        }
        try many(40, of: .m8, in: "Projects/portfolio-site/.next/cache/webpack", age: 35...36) { index in "client-production/\(index).pack.gz" }
        try clone(.k4, "Projects/northwind-ios/Podfile", age: 6)
        try many(600, of: .m1, in: "Projects/northwind-ios/Pods", age: 6...8) { index in ["Alamofire", "Kingfisher", "SnapKit", "FirebaseCore"][index % 4] + "/Sources/File\(index).swift" }
        try clone(.m256, "Projects/northwind-ios/.git/objects/pack/pack-\(random.hex(40)).pack", age: 6)
        try clone(.k4, "Projects/ml-playground/.venv/pyvenv.cfg", age: 58)
        try many(12_000, of: .k4, in: "Projects/ml-playground/.venv/lib/python3.12/site-packages", age: 58...60) { index in
            ["numpy", "pandas", "torch", "scikit_learn", "matplotlib", "jupyterlab"][index % 6] + "/module_\(index).py"
        }
        try many(150, of: .m8, in: "Projects/ml-playground/.venv/lib/python3.12/site-packages/torch/lib", age: 58...58) { index in "libtorch_part\(index).dylib" }
        try many(8, of: .m256, in: "Projects/ml-playground/data", age: 58...90) { index in "trips-2025-\(String(format: "%02d", index + 1)).parquet" }
        try clone(.k4, "Projects/rust-cli/Cargo.toml", age: 21)
        try many(120, of: .m8, in: "Projects/rust-cli/target/debug/deps", age: 21...25) { index in "lib\(["serde", "tokio", "clap", "regex"][index % 4])-\(self.random.hex(16)).rlib" }
        try many(6, of: .m64, in: "Projects/rust-cli/target/release", age: 21...21) { index in "rust-cli-\(index)" }
    }

    // MARK: Tool caches in the home folder

    func toolCaches() throws {
        try many(12_000, of: .k64, in: ".npm/_cacache/content-v2/sha512", age: 10...400) { _ in "\(self.random.hex(2))/\(self.random.hex(2))/\(self.random.hex(124))" }
        try many(600, of: .m1, in: ".npm/_cacache/content-v2/sha512", age: 10...400) { _ in "\(self.random.hex(2))/\(self.random.hex(2))/\(self.random.hex(124))" }
        try many(900, of: .m1, in: ".gradle/caches/modules-2/files-2.1", age: 30...500) { index in
            ["org.jetbrains.kotlin", "com.google.guava", "androidx.compose.ui", "io.ktor"][index % 4] + "/\(self.random.hex(40))/artifact-\(index).jar"
        }
        try many(80, of: .m8, in: ".gradle/caches/transforms-4", age: 30...500) { _ in "\(self.random.hex(32))/transformed/classes.jar" }
        try many(5_000, of: .k64, in: ".cargo/registry/src/index.crates.io-6f17d22bba15001f", age: 21...200) { index in "crate-\(index / 40)/src/file-\(index).rs" }
    }

    // MARK: Applications

    struct InventedApplication {
        let name: String
        let identifier: String
        let version: String
        let symbol: String
        let colors: (top: UInt32, bottom: UInt32)
    }

    /// Apps for the uninstaller to list. Every name and identifier is invented; the icons are drawn here.
    static let inventedApplications = [
        InventedApplication(name: "Brightcast", identifier: "fm.brightcast.player", version: "2.3.0", symbol: "antenna.radiowaves.left.and.right", colors: (0xC58BFF, 0x7B3FE4)),
        InventedApplication(name: "Kiteboard", identifier: "com.kiteboard.whiteboard", version: "1.6", symbol: "scribble.variable", colors: (0x7FE7F5, 0x2A8BD8)),
        InventedApplication(name: "Lumora", identifier: "com.lumora.Lumora", version: "3.2.1", symbol: "camera.aperture", colors: (0xFFA24C, 0xF0466E)),
        InventedApplication(name: "Orbitly", identifier: "io.orbitly.calendar", version: "1.14.2", symbol: "calendar", colors: (0x62AEFF, 0x4A56D6)),
        InventedApplication(name: "Quillnote", identifier: "app.quillnote.mac", version: "2.8", symbol: "pencil.and.scribble", colors: (0xFFD35C, 0xF29B05)),
        InventedApplication(name: "Snapfolio", identifier: "com.snapfolio.app", version: "4.0.3", symbol: "camera.viewfinder", colors: (0x45DDBB, 0x12977A)),
    ]

    /// Installs the invented apps next to the home folder, as /Applications is on a real Mac, and leaves what a
    /// photo editor used for two years leaves in the Library: Lumora is the one the uninstaller shows.
    func applications() throws {
        for application in Self.inventedApplications {
            let contents = "Applications/\(application.name).app/Contents"
            try fixture.directory("\(contents)/Resources")
            let info: [String: Any] = [
                "CFBundleIdentifier": application.identifier, "CFBundleName": application.name,
                "CFBundleExecutable": application.name, "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": application.version, "CFBundleIconFile": "AppIcon",
            ]
            let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try plist.write(to: fixture.url("\(contents)/Info.plist"))
            // A real executable: macOS marks an app whose executable it cannot run with a "prohibited" icon.
            try fixture.directory("\(contents)/MacOS")
            try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: fixture.path("\(contents)/MacOS/\(application.name)"))
            try cloneInFixture(application.name == "Lumora" ? .m256 : .m64, "\(contents)/Frameworks/\(application.name)Core.framework/\(application.name)Core", age: 120)
            try Self.writeIcon(application, to: fixture.path("\(contents)/Resources/AppIcon.icns"))
        }

        let support = "Library/Application Support/Lumora"
        try clone(.m256, "\(support)/Catalogs/Main Catalog.lumoracat/catalog.db", age: 3)
        try many(220, of: .m8, in: "\(support)/Catalogs/Main Catalog.lumoracat/Previews", age: 3...700) { _ in
            "\(self.random.hex(1).uppercased())/\(self.random.uuid()).lmprev"
        }
        try many(40, of: .k4, in: "\(support)/Presets", age: 100...600) { index in
            ["Film", "Portrait", "Street", "Landscape"][index % 4] + " \(index / 4 + 1).lmpreset"
        }
        try many(90, of: .m8, in: "Library/Caches/com.lumora.Lumora/RenderCache", age: 3...60) { _ in "\(self.random.hex(24)).cache" }
        try clone(.k4, "Library/Preferences/com.lumora.Lumora.plist", age: 3)
        try clone(.k64, "Library/Saved Application State/com.lumora.Lumora.savedState/data.data", age: 3)
        try clone(.k4, "Library/Saved Application State/com.lumora.Lumora.savedState/windows.plist", age: 3)
        try clone(.k64, "Library/HTTPStorages/com.lumora.Lumora/httpstorages.sqlite", age: 5)
        try many(12, of: .k64, in: "Library/Logs/Lumora", age: 3...200) { index in "Lumora-\(index + 1).log" }
        try clone(.k4, "Library/LaunchAgents/com.lumora.Lumora.updater.plist", age: 120)
        try clone(.k4, "Library/Preferences/app.quillnote.mac.plist", age: 20)
        try clone(.k4, "Library/Preferences/io.orbitly.calendar.plist", age: 1)
    }

    /// A plain icon — the app's colours and a white symbol on a rounded square — written as an .icns file.
    static func writeIcon(_ application: InventedApplication, to path: String) throws {
        let sides = [1_024, 512, 256, 128, 64, 32, 16]
        guard let destination = CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL, UTType.icns.identifier as CFString, sides.count, nil
        ) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path])
        }
        for side in sides {
            if let image = iconImage(application, side: side) {
                CGImageDestinationAddImage(destination, image, nil)
            }
        }
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path])
        }
    }

    private static func iconImage(_ application: InventedApplication, side: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        // The macOS icon grid: an 824-point rounded square centred on a 1024-point canvas.
        let scale = CGFloat(side) / 1_024
        let tile = NSRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * scale, yRadius: 185 * scale)
        NSGradient(starting: color(application.colors.top), ending: color(application.colors.bottom))?.draw(in: shape, angle: -90)
        let configuration = NSImage.SymbolConfiguration(pointSize: 380 * scale, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        if let glyph = NSImage(systemSymbolName: application.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
            let size = glyph.size
            glyph.draw(in: NSRect(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2, width: size.width, height: size.height))
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    // MARK: Helpers

    private func many(_ count: Int, of seed: Seed, in folder: String, age: ClosedRange<Double>, name: (Int) -> String) throws {
        for index in 0..<count {
            try clone(seed, "\(folder)/\(name(index))", age: random.days(age))
        }
    }

    private func clone(_ seed: Seed, _ relativePath: String, age: Double) throws {
        try cloneInFixture(seed, Self.home + "/" + relativePath, age: age)
    }

    private func cloneInFixture(_ seed: Seed, _ fixturePath: String, age: Double) throws {
        let destination = fixture.path(fixturePath)
        let parent = (destination as NSString).deletingLastPathComponent
        if directories.insert(parent).inserted {
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        }
        guard let source = seeds[seed] else { return }
        var target = destination
        var attempt = 1
        // Random names can meet; a second file of the same name gets a suffix, as the Finder would give it.
        while clonefile(source, target, 0) != 0 {
            guard errno == EEXIST, attempt < 50 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: target])
            }
            attempt += 1
            let url = URL(fileURLWithPath: destination)
            let stem = url.deletingPathExtension().lastPathComponent
            let name = url.pathExtension.isEmpty ? "\(stem) \(attempt)" : "\(stem) \(attempt).\(url.pathExtension)"
            target = url.deletingLastPathComponent().appendingPathComponent(name).path
        }
        let seconds = now.addingTimeInterval(-age * 86_400).timeIntervalSince1970
        let time = timespec(tv_sec: Int(seconds), tv_nsec: 0)
        var times = [time, time]
        utimensat(AT_FDCWD, target, &times, AT_SYMLINK_NOFOLLOW)
    }
}

/// Deterministic, so every run produces the same Mac.
private struct Random {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func hex(_ count: Int) -> String {
        String((0..<count).map { _ in Array("0123456789abcdef")[Int(next() % 16)] })
    }

    mutating func letters(_ count: Int) -> String {
        String((0..<count).map { _ in Array("abcdefghijklmnopqrstuvwxyz")[Int(next() % 26)] })
    }

    mutating func uuid() -> String {
        "\(hex(8))-\(hex(4))-\(hex(4))-\(hex(4))-\(hex(12))".uppercased()
    }

    mutating func swiftName() -> String {
        ["AppDelegate", "ContentView", "SettingsView", "APIClient", "ImageCache", "Persistence", "MapView", "Router"][Int(next() % 8)] + "\(next() % 1_000)"
    }

    mutating func days(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + Double(next() % 10_000) / 10_000 * (range.upperBound - range.lowerBound)
    }
}
#endif
