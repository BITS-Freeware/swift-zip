// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ZIP",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
    ],
    products: [
        .library(name: "ZIP", targets: ["ZIP"]),
    ],
    dependencies: [
        .package(url: "https://github.com/BITS-Freeware/swift-deflate", exact: "0.2.1"),
    ],
    targets: [
        .target(name: "ZIP", dependencies: [
            .product(name: "Deflate", package: "swift-deflate"),
        ]),
        .testTarget(
            name: "ZIPTests",
            dependencies: ["ZIP"],
            resources: [.copy("Conformance")]
        ),
        .executableTarget(
            name: "ZIPBench",
            dependencies: ["ZIP"],
            path: "Sources/ZIPBench"
        ),
        .executableTarget(
            name: "ZIPWriterCrossCheck",
            dependencies: ["ZIP"],
            path: "Sources/ZIPWriterCrossCheck"
        ),
        .executableTarget(
            name: "FiveGiBGate",
            dependencies: ["ZIP"],
            path: "Sources/FiveGiBGate"
        ),
    ]
)
