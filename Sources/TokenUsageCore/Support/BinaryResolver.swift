import Foundation

public struct BinaryResolver: Sendable {
    public static let agyOverrideKey = "agyBinaryPath"
    public static let codexOverrideKey = "codexBinaryPath"

    private let searchDirectories: [String]
    private let environmentPath: String?
    private let fileExists: @Sendable (String) -> Bool

    public init(
        searchDirectories: [String],
        environmentPath: String?,
        fileExists: @escaping @Sendable (String) -> Bool
    ) {
        self.searchDirectories = searchDirectories
        self.environmentPath = environmentPath
        self.fileExists = fileExists
    }

    public static let live: BinaryResolver = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return BinaryResolver(
            searchDirectories: [
                "\(home)/.local/bin",
                "/opt/homebrew/bin",
                "/usr/local/bin"
            ],
            environmentPath: ProcessInfo.processInfo.environment["PATH"],
            fileExists: { path in
                FileManager.default.isExecutableFile(atPath: path)
            }
        )
    }()

    public func resolve(binaryName: String, overridePath: String?) -> String? {
        if let overridePath {
            let trimmed = overridePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let expanded = NSString(string: trimmed).expandingTildeInPath
                if fileExists(expanded) {
                    return expanded
                }
            }
        }

        for dir in searchDirectories where !dir.isEmpty {
            let candidate = (dir as NSString).appendingPathComponent(binaryName)
            if fileExists(candidate) {
                return candidate
            }
        }

        if let environmentPath {
            for dir in environmentPath.split(separator: ":").map(String.init) where !dir.isEmpty {
                let candidate = (dir as NSString).appendingPathComponent(binaryName)
                if fileExists(candidate) {
                    return candidate
                }
            }
        }

        return nil
    }
}
