import CryptoKit
import Foundation

public struct GeminiAccountProfile: Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let geminiDirName: String
    public let providersRootPath: String

    public init(
        id: String,
        displayName: String,
        geminiDirName: String,
        providersRootPath: String
    ) {
        self.id = id
        self.displayName = displayName
        self.geminiDirName = geminiDirName
        self.providersRootPath = providersRootPath
    }
}

public struct T3AccountDiscovery: Sendable {
    public let settingsPath: String
    public let providersRootPath: String

    public init(settingsPath: String, providersRootPath: String) {
        self.settingsPath = settingsPath
        self.providersRootPath = providersRootPath
    }

    public static var live: T3AccountDiscovery {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return T3AccountDiscovery(
            settingsPath: "\(home)/.t3/userdata/settings.json",
            providersRootPath: "\(home)/.t3/userdata/providers/antigravity"
        )
    }

    public static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private struct SettingsFile: Decodable {
        let providerInstances: [String: ProviderInstanceEntry]?
    }

    private struct ProviderInstanceEntry: Decodable {
        let driver: String?
        let displayName: String?
        let enabled: Bool?
    }

    public func discoverAntigravityAccounts() -> [GeminiAccountProfile] {
        let fm = FileManager.default
        guard let data = fm.contents(atPath: settingsPath),
              let decoded = try? JSONDecoder().decode(SettingsFile.self, from: data),
              let instances = decoded.providerInstances else {
            return []
        }

        var profiles: [GeminiAccountProfile] = []
        for (instanceID, entry) in instances {
            guard entry.driver == "antigravity", entry.enabled == true else {
                continue
            }
            let hash = Self.sha256Hex(instanceID)
            let acpDir = "\(providersRootPath)/\(hash)/antigravity-acp"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: acpDir, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let rawName = entry.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let displayName = rawName.isEmpty ? instanceID : rawName
            profiles.append(
                GeminiAccountProfile(
                    id: instanceID,
                    displayName: displayName,
                    geminiDirName: hash,
                    providersRootPath: providersRootPath
                )
            )
        }

        return profiles.sorted { lhs, rhs in
            if lhs.id == "antigravity" && rhs.id != "antigravity" { return true }
            if rhs.id == "antigravity" && lhs.id != "antigravity" { return false }
            let nameOrder = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }
}
