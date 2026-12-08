// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TokieTracking",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TokieTracking", targets: ["TokieTracking"]),
    ],
    dependencies: [
        .package(path: "../TokieCore"),
    ],
    targets: [
        .target(
            name: "TokieTracking",
            dependencies: ["TokieCore"],
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("EventKit"),
                .linkedFramework("IOKit"),
            ]
        ),
        .testTarget(
            name: "TokieTrackingTests",
            dependencies: ["TokieTracking"]
        ),
    ]
)
