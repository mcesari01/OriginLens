// swift-tools-version: 6.0
import PackageDescription

// The knowledge pipeline is a developer tool, not part of the OriginLens app.
// It turns reviewed sources and human-written claims into a signed, versioned knowledge pack.
// It depends on OriginLensKit only for the pack schema and validator, so both sides can never drift.
let package = Package(
    name: "KnowledgePipeline",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "knowledge-pipeline", targets: ["knowledge-pipeline"]),
        .library(name: "KnowledgePipelineKit", targets: ["KnowledgePipelineKit"]),
    ],
    dependencies: [
        .package(path: "../OriginLensKit"),
    ],
    targets: [
        .target(
            name: "KnowledgePipelineKit",
            dependencies: [
                .product(name: "OriginLensCore", package: "OriginLensKit"),
                .product(name: "OriginLensClassification", package: "OriginLensKit"),
                .product(name: "OriginLensKnowledge", package: "OriginLensKit"),
            ]
        ),
        .executableTarget(
            name: "knowledge-pipeline",
            dependencies: ["KnowledgePipelineKit"]
        ),
        .testTarget(
            name: "KnowledgePipelineKitTests",
            dependencies: ["KnowledgePipelineKit"]
        ),
    ]
)
