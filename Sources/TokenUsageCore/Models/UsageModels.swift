import Foundation

public enum ProviderID: String, CaseIterable, Sendable, Hashable {
    case gemini
    case codex

    public var shortCode: String {
        switch self {
        case .gemini: return "G"
        case .codex: return "C"
        }
    }

    public var defaultDisplayName: String {
        switch self {
        case .gemini: return "Gemini Models"
        case .codex: return "Codex"
        }
    }
}

public enum QuotaWindowKind: String, Sendable, Hashable {
    case fiveHour
    case weekly

    public var displayTitle: String {
        switch self {
        case .fiveHour: return "5h limit"
        case .weekly: return "Weekly limit"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .weekly: return 0
        case .fiveHour: return 1
        }
    }
}

public enum QuotaHealth: Sendable, Equatable {
    case healthy
    case warning
    case critical
    case unavailable

    public static func from(remainingPercent: Int?) -> QuotaHealth {
        guard let remainingPercent else { return .unavailable }
        if remainingPercent > 50 {
            return .healthy
        } else if remainingPercent > 20 {
            return .warning
        } else {
            return .critical
        }
    }
}

public struct QuotaWindow: Sendable, Equatable, Identifiable {
    public var id: String { kind.rawValue }
    public let kind: QuotaWindowKind
    public let remainingPercent: Int
    public let resetsAt: Date?

    public init(kind: QuotaWindowKind, remainingPercent: Int, resetsAt: Date?) {
        self.kind = kind
        self.remainingPercent = max(0, min(100, remainingPercent))
        self.resetsAt = resetsAt
    }

    public var health: QuotaHealth {
        QuotaHealth.from(remainingPercent: remainingPercent)
    }
}

public struct DailyTokenPoint: Sendable, Equatable, Identifiable {
    public var id: Date { dayStart }
    public let dayStart: Date
    public let totalTokens: Int64
    public let inputTokens: Int64
    public let cachedInputTokens: Int64
    public let outputTokens: Int64
    public let reasoningTokens: Int64

    public init(
        dayStart: Date,
        totalTokens: Int64,
        inputTokens: Int64,
        cachedInputTokens: Int64,
        outputTokens: Int64,
        reasoningTokens: Int64
    ) {
        self.dayStart = dayStart
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
    }
}

public struct ModelTokenBreakdown: Sendable, Equatable, Identifiable {
    public var id: String { modelName }
    public let modelName: String
    public let todayTokens: Int64
    public let sevenDayTokens: Int64
    public let cachedInputTokens: Int64
    public let reasoningTokens: Int64

    public init(
        modelName: String,
        todayTokens: Int64,
        sevenDayTokens: Int64,
        cachedInputTokens: Int64,
        reasoningTokens: Int64
    ) {
        self.modelName = modelName
        self.todayTokens = todayTokens
        self.sevenDayTokens = sevenDayTokens
        self.cachedInputTokens = cachedInputTokens
        self.reasoningTokens = reasoningTokens
    }
}

public struct ProfileTokenBreakdown: Sendable, Equatable, Identifiable {
    public var id: String { profileName }
    public let profileName: String
    public let todayTokens: Int64
    public let sevenDayTokens: Int64

    public init(profileName: String, todayTokens: Int64, sevenDayTokens: Int64) {
        self.profileName = profileName
        self.todayTokens = todayTokens
        self.sevenDayTokens = sevenDayTokens
    }
}

public struct TokenUsageSummary: Sendable, Equatable {
    public let todayTokens: Int64
    public let sevenDayTokens: Int64
    public let dailySeries: [DailyTokenPoint]
    public let byModel: [ModelTokenBreakdown]
    public let byProfile: [ProfileTokenBreakdown]

    public init(
        todayTokens: Int64,
        sevenDayTokens: Int64,
        dailySeries: [DailyTokenPoint],
        byModel: [ModelTokenBreakdown],
        byProfile: [ProfileTokenBreakdown]
    ) {
        self.todayTokens = todayTokens
        self.sevenDayTokens = sevenDayTokens
        self.dailySeries = dailySeries
        self.byModel = byModel
        self.byProfile = byProfile
    }

    public static let empty = TokenUsageSummary(
        todayTokens: 0,
        sevenDayTokens: 0,
        dailySeries: [],
        byModel: [],
        byProfile: []
    )

    public static func emptySeries(endingOn now: Date, calendar: Calendar = .current) -> TokenUsageSummary {
        let todayStart = calendar.startOfDay(for: now)
        let points: [DailyTokenPoint] = (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -(6 - offset), to: todayStart) else {
                return nil
            }
            return DailyTokenPoint(
                dayStart: day,
                totalTokens: 0,
                inputTokens: 0,
                cachedInputTokens: 0,
                outputTokens: 0,
                reasoningTokens: 0
            )
        }
        return TokenUsageSummary(
            todayTokens: 0,
            sevenDayTokens: 0,
            dailySeries: points,
            byModel: [],
            byProfile: []
        )
    }
}

public struct AccountQuotaSnapshot: Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let windows: [QuotaWindow]
    public let tokens: TokenUsageSummary
    public let errorMessage: String?

    public init(
        id: String,
        displayName: String,
        windows: [QuotaWindow],
        tokens: TokenUsageSummary,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.windows = windows.sorted { $0.kind.sortOrder < $1.kind.sortOrder }
        self.tokens = tokens
        self.errorMessage = errorMessage
    }

    public var lowestRemainingPercent: Int? {
        windows.map(\.remainingPercent).min()
    }

    public var health: QuotaHealth {
        QuotaHealth.from(remainingPercent: lowestRemainingPercent)
    }
}

public struct ProviderSnapshot: Sendable, Equatable, Identifiable {
    public let id: ProviderID
    public let displayName: String
    public let planLabel: String?
    public let windows: [QuotaWindow]
    public let tokens: TokenUsageSummary
    public let accounts: [AccountQuotaSnapshot]
    public let fetchedAt: Date
    public let isStale: Bool
    public let errorMessage: String?

    public init(
        id: ProviderID,
        displayName: String,
        planLabel: String?,
        windows: [QuotaWindow],
        tokens: TokenUsageSummary,
        accounts: [AccountQuotaSnapshot] = [],
        fetchedAt: Date,
        isStale: Bool,
        errorMessage: String?
    ) {
        self.id = id
        self.displayName = displayName
        self.planLabel = planLabel
        self.windows = windows.sorted { $0.kind.sortOrder < $1.kind.sortOrder }
        self.tokens = tokens
        self.accounts = accounts
        self.fetchedAt = fetchedAt
        self.isStale = isStale
        self.errorMessage = errorMessage
    }

    public var lowestRemainingPercent: Int? {
        windows.map(\.remainingPercent).min()
    }

    public var health: QuotaHealth {
        QuotaHealth.from(remainingPercent: lowestRemainingPercent)
    }

    public var headerTitle: String {
        if let planLabel, !planLabel.isEmpty {
            return "\(displayName) (\(planLabel))"
        }
        return displayName
    }
}

public enum RefreshInterval: Int, CaseIterable, Sendable {
    case oneMinute = 60
    case twoMinutes = 120
    case fiveMinutes = 300
    case paused = 0

    public var displayLabel: String {
        switch self {
        case .oneMinute: return "1m"
        case .twoMinutes: return "2m"
        case .fiveMinutes: return "5m"
        case .paused: return "Paused"
        }
    }

    public var menuTitle: String {
        switch self {
        case .oneMinute: return "1 min"
        case .twoMinutes: return "2 min"
        case .fiveMinutes: return "5 min"
        case .paused: return "Paused"
        }
    }
}

public protocol UsageProvider: Sendable {
    var id: ProviderID { get }
    func fetch(now: Date) async -> Result<ProviderSnapshot, Error>
}
