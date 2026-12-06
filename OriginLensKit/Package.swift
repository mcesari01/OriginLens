// swift-tools-version: 6.0
import PackageDescription

// OriginLensKit contains every piece of OriginLens that does not need AppKit or SwiftUI.
// Module boundaries (dependencies point downwards only):
//
//   OriginLensCore            models, safety model, protected-path policy, repositories (protocols)
//   OriginLensClassification  deterministic rule catalog, engine, provider abstraction
//   OriginLensKnowledge       curated, offline knowledge packs: sources, evidence tiers, conflicts
//   OriginLensScanner         scoped scanning, tree store, permissions, duplicates, suggestions
//   OriginLensPersistence     SQLite + UserDefaults implementations of the Core repositories
//   OriginLensCleanup         dry-run planner, Trash executor, journal, recovery
//   OriginLensUninstall       installed applications, the data they leave behind, uninstall assessments
//   OriginLensTestSupport     synthetic fixtures (used by tests and the app's UI-test mode)
let package = Package(
    name: "OriginLensKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OriginLensCore", targets: ["OriginLensCore"]),
        .library(name: "OriginLensClassification", targets: ["OriginLensClassification"]),
        .library(name: "OriginLensKnowledge", targets: ["OriginLensKnowledge"]),
        .library(name: "OriginLensScanner", targets: ["OriginLensScanner"]),
        .library(name: "OriginLensPersistence", targets: ["OriginLensPersistence"]),
        .library(name: "OriginLensCleanup", targets: ["OriginLensCleanup"]),
        .library(name: "OriginLensUninstall", targets: ["OriginLensUninstall"]),
        .library(name: "OriginLensTestSupport", targets: ["OriginLensTestSupport"]),
    ],
    targets: [
        .target(
            name: "OriginLensCore",
            resources: [.process("Resources")]
        ),
        .target(
            name: "OriginLensClassification",
            dependencies: ["OriginLensCore"]
        ),
        .target(
            name: "OriginLensKnowledge",
            dependencies: ["OriginLensCore", "OriginLensClassification"],
            resources: [.process("Resources")]
        ),
        .target(
            name: "OriginLensScanner",
            dependencies: ["OriginLensCore", "OriginLensClassification"]
        ),
        .target(
            name: "OriginLensPersistence",
            dependencies: ["OriginLensCore"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(
            name: "OriginLensCleanup",
            dependencies: ["OriginLensCore", "OriginLensClassification"]
        ),
        .target(
            name: "OriginLensUninstall",
            dependencies: ["OriginLensCore", "OriginLensClassification"]
        ),
        .executableTarget(
            name: "originlens-rules",
            dependencies: ["OriginLensCore", "OriginLensClassification"]
        ),
        .target(
            name: "OriginLensTestSupport",
            dependencies: [
                "OriginLensCore", "OriginLensClassification", "OriginLensKnowledge", "OriginLensScanner",
                "OriginLensCleanup", "OriginLensUninstall",
            ]
        ),
        .testTarget(
            name: "OriginLensCoreTests",
            dependencies: ["OriginLensCore"]
        ),
        .testTarget(
            name: "OriginLensClassificationTests",
            dependencies: ["OriginLensCore", "OriginLensClassification", "OriginLensTestSupport"]
        ),
        .testTarget(
            name: "OriginLensKnowledgeTests",
            dependencies: [
                "OriginLensCore", "OriginLensClassification", "OriginLensKnowledge", "OriginLensScanner",
                "OriginLensCleanup", "OriginLensTestSupport",
            ]
        ),
        .testTarget(
            name: "OriginLensScannerTests",
            dependencies: ["OriginLensCore", "OriginLensClassification", "OriginLensScanner", "OriginLensTestSupport"]
        ),
        .testTarget(
            name: "OriginLensPersistenceTests",
            dependencies: ["OriginLensCore", "OriginLensPersistence", "OriginLensScanner", "OriginLensTestSupport"]
        ),
        .testTarget(
            name: "OriginLensCleanupTests",
            dependencies: ["OriginLensCore", "OriginLensClassification", "OriginLensCleanup", "OriginLensTestSupport"]
        ),
        .testTarget(
            name: "OriginLensUninstallTests",
            dependencies: ["OriginLensCore", "OriginLensClassification", "OriginLensUninstall", "OriginLensCleanup", "OriginLensTestSupport"]
        ),
        .testTarget(
            name: "OriginLensPerformanceTests",
            dependencies: ["OriginLensCore", "OriginLensClassification", "OriginLensScanner", "OriginLensTestSupport"]
        ),
    ]
)
