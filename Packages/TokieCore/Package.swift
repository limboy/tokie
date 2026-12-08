// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TokieCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TokieCore", targets: ["TokieCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "TokieCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(
            name: "TokieCoreTests",
            dependencies: ["TokieCore"]
        ),
    ]
)
