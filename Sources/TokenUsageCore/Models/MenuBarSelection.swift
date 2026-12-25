import Foundation

public enum MenuBarItemID: Sendable, Hashable, Codable {
    case provider(ProviderID)
    case account(provider: ProviderID, accountID: String)

    public var storageKey: String {
        switch self {
        case .provider(let providerID):
            return providerID.rawValue
        case .account(let providerID, let accountID):
            return "\(providerID.rawValue):\(accountID)"
        }
    }

    public init?(storageKey: String) {
        if let separatorIndex = storageKey.firstIndex(of: ":") {
            let providerPart = String(storageKey[..<separatorIndex])
            let accountPart = String(storageKey[storageKey.index(after: separatorIndex)...])
            guard let providerID = ProviderID(rawValue: providerPart), !accountPart.isEmpty else {
                return nil
            }
            self = .account(provider: providerID, accountID: accountPart)
        } else {
            guard let providerID = ProviderID(rawValue: storageKey) else {
                return nil
            }
            self = .provider(providerID)
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = MenuBarItemID(storageKey: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid MenuBarItemID storage key: \(raw)"
            )
        }
        self = parsed
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageKey)
    }
}

public struct MenuBarPinSelection: Sendable, Equatable, Codable {
    public var isCustomized: Bool
    public var pinnedItemKeys: Set<String>

    public static let defaultSelection = MenuBarPinSelection(
        isCustomized: false,
        pinnedItemKeys: []
    )

    public init(isCustomized: Bool = false, pinnedItemKeys: Set<String> = []) {
        self.isCustomized = isCustomized
        self.pinnedItemKeys = pinnedItemKeys
    }

    public func effectivePinnedKeys(for snapshots: [ProviderID: ProviderSnapshot]) -> Set<String> {
        if isCustomized {
            return pinnedItemKeys
        }

        var keys: Set<String> = []
        for providerID in ProviderID.allCases {
            if let snapshot = snapshots[providerID], snapshot.accounts.count > 1 {
                let picked = snapshot.accounts.first(where: { !$0.windows.isEmpty }) ?? snapshot.accounts[0]
                keys.insert(MenuBarItemID.account(provider: providerID, accountID: picked.id).storageKey)
            } else {
                keys.insert(MenuBarItemID.provider(providerID).storageKey)
            }
        }
        return keys
    }

    public func isPinned(_ item: MenuBarItemID, snapshots: [ProviderID: ProviderSnapshot]) -> Bool {
        let effective = effectivePinnedKeys(for: snapshots)
        switch item {
        case .provider(let providerID):
            if effective.contains(item.storageKey) {
                return true
            }
            if let snapshot = snapshots[providerID] {
                if snapshot.accounts.count == 1 {
                    let singleKey = MenuBarItemID.account(
                        provider: providerID,
                        accountID: snapshot.accounts[0].id
                    ).storageKey
                    return effective.contains(singleKey)
                }
                return false
            }
            let prefix = "\(providerID.rawValue):"
            return effective.contains(where: { $0.hasPrefix(prefix) })

        case .account:
            return effective.contains(item.storageKey)
        }
    }

    public mutating func toggle(_ item: MenuBarItemID, snapshots: [ProviderID: ProviderSnapshot]) {
        if !isCustomized {
            pinnedItemKeys = effectivePinnedKeys(for: snapshots)
            isCustomized = true
        }

        if isPinned(item, snapshots: snapshots) {
            pinnedItemKeys.remove(item.storageKey)
            if case .provider(let providerID) = item {
                if let snapshot = snapshots[providerID], snapshot.accounts.count == 1 {
                    let singleKey = MenuBarItemID.account(
                        provider: providerID,
                        accountID: snapshot.accounts[0].id
                    ).storageKey
                    pinnedItemKeys.remove(singleKey)
                } else if snapshots[providerID] == nil {
                    let prefix = "\(providerID.rawValue):"
                    pinnedItemKeys = pinnedItemKeys.filter { !$0.hasPrefix(prefix) }
                }
            }
        } else {
            pinnedItemKeys.insert(item.storageKey)
        }
    }
}

public struct MenuBarColumn: Sendable, Equatable {
    public let providerID: ProviderID
    public let segments: [MenuBarDualSegment]

    public init(providerID: ProviderID, segments: [MenuBarDualSegment]) {
        self.providerID = providerID
        self.segments = segments
    }
}
