// swift-tools-version: 6.0
import Foundation
import PackageDescription

let cltTestingPluginPath = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let developerDir = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] ?? ""
let sdkRoot = ProcessInfo.processInfo.environment["SDKROOT"] ?? ""
let isUsingXcode = developerDir.contains("Xcode") || sdkRoot.contains("Xcode")
let testSwiftSettings: [SwiftSetting] = (!isUsingXcode && FileManager.default.fileExists(atPath: cltTestingPluginPath))
    ? [.unsafeFlags(["-plugin-path", cltTestingPluginPath])]
    : []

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
            swiftSettings: testSwiftSettings
        )
    ]
)
