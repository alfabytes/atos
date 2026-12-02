import Foundation

public enum APICurrency: String, Codable, CaseIterable, Sendable, Equatable {
    case usd = "USD"
    case idr = "IDR"

    public var displayCode: String { rawValue }
}

public enum APIProviderKind: String, Codable, CaseIterable, Sendable, Equatable {
    case openRouter
    case customJSON

    public var displayTitle: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .customJSON: return "Custom REST API"
        }
    }
}

public enum SecretUpdate: Sendable, Equatable {
    case unchanged
    case set(String)
    case clear
}

public struct APIProviderConfig: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var shortTag: String
    public var kind: APIProviderKind
    public var currency: APICurrency
    public var pinToMenuBar: Bool
    public var endpointURLString: String
    public var authHeaderName: String
    public var authHeaderPrefix: String
    public var remainingJSONPath: String
    public var limitJSONPath: String
    public var todaySpendJSONPath: String
    public var sevenDaySpendJSONPath: String
    public var thirtyDaySpendJSONPath: String
    public var totalSpendJSONPath: String

    public init(
        id: UUID = UUID(),
        name: String,
        shortTag: String,
        kind: APIProviderKind,
        currency: APICurrency,
        pinToMenuBar: Bool = false,
        endpointURLString: String = "",
        authHeaderName: String = "Authorization",
        authHeaderPrefix: String = "Bearer ",
        remainingJSONPath: String = "",
        limitJSONPath: String = "",
        todaySpendJSONPath: String = "",
        sevenDaySpendJSONPath: String = "",
        thirtyDaySpendJSONPath: String = "",
        totalSpendJSONPath: String = ""
    ) {
        self.id = id
        self.name = name
        self.shortTag = shortTag
        self.kind = kind
        self.currency = currency
        self.pinToMenuBar = pinToMenuBar
        self.endpointURLString = endpointURLString
        self.authHeaderName = authHeaderName
        self.authHeaderPrefix = authHeaderPrefix
        self.remainingJSONPath = remainingJSONPath
        self.limitJSONPath = limitJSONPath
        self.todaySpendJSONPath = todaySpendJSONPath
        self.sevenDaySpendJSONPath = sevenDaySpendJSONPath
        self.thirtyDaySpendJSONPath = thirtyDaySpendJSONPath
        self.totalSpendJSONPath = totalSpendJSONPath
    }

    public var normalizedShortTag: String {
        let trimmed = shortTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return String(trimmed.prefix(4)).uppercased()
        }
        let fallback = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "API" : String(fallback.prefix(2)).uppercased()
    }

    public static func openRouterPreset(
        id: UUID = UUID(),
        name: String = "OpenRouter",
        shortTag: String = "OR",
        pinToMenuBar: Bool = false
    ) -> APIProviderConfig {
        APIProviderConfig(
            id: id,
            name: name,
            shortTag: shortTag,
            kind: .openRouter,
            currency: .usd,
            pinToMenuBar: pinToMenuBar
        )
    }

    public static func nusaRouterPreset(
        id: UUID = UUID(),
        name: String = "NusaRouter",
        shortTag: String = "NR",
        pinToMenuBar: Bool = false
    ) -> APIProviderConfig {
        APIProviderConfig(
            id: id,
            name: name,
            shortTag: shortTag,
            kind: .customJSON,
            currency: .idr,
            pinToMenuBar: pinToMenuBar,
            endpointURLString: "",
            authHeaderName: "Authorization",
            authHeaderPrefix: "Bearer ",
            remainingJSONPath: "data.balance",
            limitJSONPath: "data.limit",
            todaySpendJSONPath: "data.usage_daily",
            sevenDaySpendJSONPath: "data.usage_weekly",
            thirtyDaySpendJSONPath: "data.usage_monthly",
            totalSpendJSONPath: "data.usage"
        )
    }
}

public struct APIUsageSnapshot: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let name: String
    public let shortTag: String
    public let kind: APIProviderKind
    public let currency: APICurrency
    public let remainingCredits: Double?
    public let totalLimit: Double?
    public let todaySpend: Double?
    public let sevenDaySpend: Double?
    public let thirtyDaySpend: Double?
    public let totalSpend: Double?
    public let limitResetLabel: String?
    public let keyLabel: String?
    public let fetchedAt: Date
    public let isStale: Bool
    public let errorMessage: String?

    public init(
        id: UUID,
        name: String,
        shortTag: String,
        kind: APIProviderKind,
        currency: APICurrency,
        remainingCredits: Double? = nil,
        totalLimit: Double? = nil,
        todaySpend: Double? = nil,
        sevenDaySpend: Double? = nil,
        thirtyDaySpend: Double? = nil,
        totalSpend: Double? = nil,
        limitResetLabel: String? = nil,
        keyLabel: String? = nil,
        fetchedAt: Date,
        isStale: Bool,
        errorMessage: String?
    ) {
        self.id = id
        self.name = name
        self.shortTag = shortTag
        self.kind = kind
        self.currency = currency
        self.remainingCredits = remainingCredits
        self.totalLimit = totalLimit
        self.todaySpend = todaySpend
        self.sevenDaySpend = sevenDaySpend
        self.thirtyDaySpend = thirtyDaySpend
        self.totalSpend = totalSpend
        self.limitResetLabel = limitResetLabel
        self.keyLabel = keyLabel
        self.fetchedAt = fetchedAt
        self.isStale = isStale
        self.errorMessage = errorMessage
    }

    public var remainingPercent: Int? {
        guard let remainingCredits, let totalLimit, totalLimit > 0 else {
            return nil
        }
        let pct = Int(((remainingCredits / totalLimit) * 100.0).rounded())
        return max(0, min(100, pct))
    }

    public var health: QuotaHealth {
        if let pct = remainingPercent {
            return QuotaHealth.from(remainingPercent: pct)
        }
        if let remainingCredits {
            return remainingCredits <= 0 ? .critical : .healthy
        }
        if todaySpend != nil || sevenDaySpend != nil || thirtyDaySpend != nil || totalSpend != nil {
            return .healthy
        }
        return .unavailable
    }

    public var hasAnySpendMetrics: Bool {
        todaySpend != nil || sevenDaySpend != nil || thirtyDaySpend != nil || totalSpend != nil
    }
}
