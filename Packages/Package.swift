// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TokiePackages",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TokieCore", targets: ["TokieCore"]),
        .library(name: "TokieTracking", targets: ["TokieTracking"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "TokieCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            path: "TokieCore/Sources/TokieCore"
        ),
        .testTarget(
            name: "TokieCoreTests",
            dependencies: ["TokieCore"],
            path: "TokieCore/Tests/TokieCoreTests"
        ),
        .target(
            name: "TokieTracking",
            dependencies: ["TokieCore"],
            path: "TokieTracking/Sources/TokieTracking",
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("IOKit"),
            ]
        ),
        .testTarget(
            name: "TokieTrackingTests",
            dependencies: ["TokieTracking"],
            path: "TokieTracking/Tests/TokieTrackingTests"
        ),
    ]
)
