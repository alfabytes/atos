// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TokenUsage",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "TokenUsageCore", targets: ["TokenUsageCore"]),
        .executable(name: "TokenUsage", targets: ["TokenUsage"])
    ],
    targets: [
        .target(
            name: "TokenUsageCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "TokenUsage",
            dependencies: ["TokenUsageCore"]
        ),
        .testTarget(
            name: "TokenUsageCoreTests",
            dependencies: ["TokenUsageCore"],
            swiftSettings: [
                .unsafeFlags([
                    "-plugin-path",
                    "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
                ])
            ]
        )
    ]
)
