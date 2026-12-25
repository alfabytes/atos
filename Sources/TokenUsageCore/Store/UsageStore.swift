import Combine
import Foundation

@MainActor
public final class UsageStore: ObservableObject {
    public static let showChartsKey = "showCharts"
    public static let refreshIntervalKey = "refreshIntervalSeconds"
    public static let apiConfigsKey = "apiProviderConfigs"
    public static let menuBarSelectionKey = "menuBarPinSelection"

    @Published public private(set) var snapshots: [ProviderID: ProviderSnapshot] = [:]
    @Published public private(set) var apiConfigs: [APIProviderConfig] = []
    @Published public private(set) var apiSnapshots: [UUID: APIUsageSnapshot] = [:]
    @Published public private(set) var menuBarSelection: MenuBarPinSelection = .defaultSelection
    @Published public private(set) var isRefreshing: Bool = false
    @Published public private(set) var lastUpdatedAt: Date?
    @Published public private(set) var countdownNow: Date
    @Published public var expandedProviders: Set<ProviderID> = []

    @Published public var showCharts: Bool {
        didSet {
            userDefaults.set(showCharts, forKey: Self.showChartsKey)
        }
    }

    @Published public var refreshInterval: RefreshInterval {
        didSet {
            userDefaults.set(refreshInterval.rawValue, forKey: Self.refreshIntervalKey)
            if timersRunning {
                armRefreshTimer()
            }
        }
    }

    public var pinnedAPISegments: [MenuBarAPISegment] {
        guard isAPIProvidersEnabled else { return [] }
        return apiConfigs
            .filter(\.pinToMenuBar)
            .map { UsageFormatters.menuBarAPISegment(config: $0, snapshot: apiSnapshots[$0.id]) }
    }

    public let isAPIProvidersEnabled: Bool

    private let providers: [any UsageProvider]
    private let userDefaults: UserDefaults
    private let nowProvider: @Sendable () -> Date
    private let secretStore: any SecretStore
    private let httpFetcher: HTTPDataFetcher
    private let environment: [String: String]

    private var refreshTask: Task<Void, Never>?
    private var autoRefreshTimerTask: Task<Void, Never>?
    private var countdownTimerTask: Task<Void, Never>?
    private var timersRunning = false

    public init(
        providers: [any UsageProvider],
        userDefaults: UserDefaults = .standard,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        secretStore: any SecretStore = KeychainSecretStore(),
        httpFetcher: @escaping HTTPDataFetcher = URLSessionHTTPFetcher.live,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        enableAPIProviders: Bool = true
    ) {
        self.providers = providers
        self.userDefaults = userDefaults
        self.nowProvider = nowProvider
        self.secretStore = secretStore
        self.httpFetcher = httpFetcher
        self.environment = environment
        self.isAPIProvidersEnabled = enableAPIProviders
        self.countdownNow = nowProvider()

        if userDefaults.object(forKey: Self.showChartsKey) != nil {
            self.showCharts = userDefaults.bool(forKey: Self.showChartsKey)
        } else {
            self.showCharts = false
        }

        if userDefaults.object(forKey: Self.refreshIntervalKey) != nil,
           let saved = RefreshInterval(rawValue: userDefaults.integer(forKey: Self.refreshIntervalKey)) {
            self.refreshInterval = saved
        } else {
            self.refreshInterval = .twoMinutes
        }

        if let data = userDefaults.data(forKey: Self.apiConfigsKey),
           let decoded = try? JSONDecoder().decode([APIProviderConfig].self, from: data) {
            self.apiConfigs = decoded
        }

        if let data = userDefaults.data(forKey: Self.menuBarSelectionKey),
           let decoded = try? JSONDecoder().decode(MenuBarPinSelection.self, from: data) {
            self.menuBarSelection = decoded
        } else {
            self.menuBarSelection = .defaultSelection
        }
    }

    public func hasStoredAPIKey(for configID: UUID) -> Bool {
        if let value = try? secretStore.loadSecret(for: configID.uuidString) {
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return false
    }

    public func upsertAPIProvider(_ config: APIProviderConfig, secretUpdate: SecretUpdate) async {
        switch secretUpdate {
        case .unchanged:
            break
        case .set(let rawSecret):
            let trimmed = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                try? secretStore.deleteSecret(for: config.id.uuidString)
            } else {
                try? secretStore.saveSecret(trimmed, for: config.id.uuidString)
            }
        case .clear:
            try? secretStore.deleteSecret(for: config.id.uuidString)
        }

        if let existingIdx = apiConfigs.firstIndex(where: { $0.id == config.id }) {
            apiConfigs[existingIdx] = config
        } else {
            apiConfigs.append(config)
        }
        persistAPIConfigs()
        await refreshAPIProvider(id: config.id)
    }

    public func removeAPIProvider(id: UUID) {
        apiConfigs.removeAll { $0.id == id }
        apiSnapshots.removeValue(forKey: id)
        try? secretStore.deleteSecret(for: id.uuidString)
        persistAPIConfigs()
    }

    public func togglePinAPIProvider(id: UUID) {
        guard let idx = apiConfigs.firstIndex(where: { $0.id == id }) else { return }
        apiConfigs[idx].pinToMenuBar.toggle()
        persistAPIConfigs()
    }

    public func refreshAPIProvider(id: UUID) async {
        guard let config = apiConfigs.first(where: { $0.id == id }) else { return }
        let fetchTime = nowProvider()
        let result = await fetchAPISnapshot(config: config, now: fetchTime)
        applyAPIResult(config: config, result: result, fetchTime: fetchTime)
        lastUpdatedAt = nowProvider()
        countdownNow = lastUpdatedAt ?? fetchTime
    }

    private func persistAPIConfigs() {
        if let encoded = try? JSONEncoder().encode(apiConfigs) {
            userDefaults.set(encoded, forKey: Self.apiConfigsKey)
        }
    }

    public func isPinnedToMenuBar(_ item: MenuBarItemID) -> Bool {
        menuBarSelection.isPinned(item, snapshots: snapshots)
    }

    public func toggleMenuBarPin(_ item: MenuBarItemID) {
        menuBarSelection.toggle(item, snapshots: snapshots)
        if let encoded = try? JSONEncoder().encode(menuBarSelection) {
            userDefaults.set(encoded, forKey: Self.menuBarSelectionKey)
        }
    }

    public func toggleExpanded(_ id: ProviderID) {
        if expandedProviders.contains(id) {
            expandedProviders.remove(id)
        } else {
            expandedProviders.insert(id)
        }
    }

    public func refreshAll() async {
        if let existing = refreshTask {
            await existing.value
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.performRefresh()
        }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    public func refreshIfStale(thresholdSeconds: TimeInterval = 30) async {
        let now = nowProvider()
        countdownNow = now
        if let lastUpdatedAt, now.timeIntervalSince(lastUpdatedAt) < thresholdSeconds {
            return
        }
        await refreshAll()
    }

    public func startTimers() {
        timersRunning = true
        armRefreshTimer()
        armCountdownTimer()
    }

    public func stopTimers() {
        timersRunning = false
        autoRefreshTimerTask?.cancel()
        autoRefreshTimerTask = nil
        countdownTimerTask?.cancel()
        countdownTimerTask = nil
    }

    private func armRefreshTimer() {
        autoRefreshTimerTask?.cancel()
        autoRefreshTimerTask = nil

        let seconds = refreshInterval.rawValue
        guard seconds > 0 else { return }

        autoRefreshTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                if Task.isCancelled { break }
                guard let self else { break }
                await self.refreshAll()
            }
        }
    }

    private func armCountdownTimer() {
        countdownTimerTask?.cancel()
        countdownTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 1_000_000_000)
                if Task.isCancelled { break }
                guard let self else { break }
                self.countdownNow = self.nowProvider()
            }
        }
    }

    private func performRefresh() async {
        isRefreshing = true
        let fetchTime = nowProvider()
        countdownNow = fetchTime

        enum RefreshOutcome: Sendable {
            case subscription(ProviderID, Result<ProviderSnapshot, Error>)
            case api(APIProviderConfig, Result<APIUsageSnapshot, Error>)
        }

        let currentProviders = providers
        let currentAPIConfigs = isAPIProvidersEnabled ? apiConfigs : []
        let storeRef = secretStore
        let fetcherRef = httpFetcher
        let envRef = environment

        await withTaskGroup(of: RefreshOutcome.self) { group in
            for provider in currentProviders {
                group.addTask {
                    let result = await provider.fetch(now: fetchTime)
                    return .subscription(provider.id, result)
                }
            }
            for config in currentAPIConfigs {
                group.addTask {
                    let key = try? storeRef.loadSecret(for: config.id.uuidString)
                    let result = await Self.fetchAPISnapshot(
                        config: config,
                        apiKey: key,
                        environment: envRef,
                        now: fetchTime,
                        fetcher: fetcherRef
                    )
                    return .api(config, result)
                }
            }
            for await outcome in group {
                switch outcome {
                case .subscription(let providerID, let result):
                    applyProviderResult(providerID: providerID, result: result, fetchTime: fetchTime)
                case .api(let config, let result):
                    applyAPIResult(config: config, result: result, fetchTime: fetchTime)
                }
            }
        }

        lastUpdatedAt = nowProvider()
        countdownNow = lastUpdatedAt ?? fetchTime
        isRefreshing = false
    }

    private func fetchAPISnapshot(config: APIProviderConfig, now: Date) async -> Result<APIUsageSnapshot, Error> {
        let key = try? secretStore.loadSecret(for: config.id.uuidString)
        return await Self.fetchAPISnapshot(
            config: config,
            apiKey: key,
            environment: environment,
            now: now,
            fetcher: httpFetcher
        )
    }

    private nonisolated static func fetchAPISnapshot(
        config: APIProviderConfig,
        apiKey: String?,
        environment: [String: String],
        now: Date,
        fetcher: HTTPDataFetcher
    ) async -> Result<APIUsageSnapshot, Error> {
        switch config.kind {
        case .openRouter:
            return await OpenRouterProvider.fetch(
                config: config,
                apiKey: apiKey,
                environment: environment,
                now: now,
                fetcher: fetcher
            )
        case .customJSON:
            return await CustomAPIUsageProvider.fetch(
                config: config,
                apiKey: apiKey,
                now: now,
                fetcher: fetcher
            )
        }
    }

    private func applyAPIResult(
        config: APIProviderConfig,
        result: Result<APIUsageSnapshot, Error>,
        fetchTime: Date
    ) {
        switch result {
        case .success(let snapshot):
            apiSnapshots[config.id] = snapshot
        case .failure(let error):
            if let prior = apiSnapshots[config.id] {
                apiSnapshots[config.id] = APIUsageSnapshot(
                    id: prior.id,
                    name: config.name,
                    shortTag: config.normalizedShortTag,
                    kind: config.kind,
                    currency: config.currency,
                    remainingCredits: prior.remainingCredits,
                    totalLimit: prior.totalLimit,
                    todaySpend: prior.todaySpend,
                    sevenDaySpend: prior.sevenDaySpend,
                    thirtyDaySpend: prior.thirtyDaySpend,
                    totalSpend: prior.totalSpend,
                    limitResetLabel: prior.limitResetLabel,
                    keyLabel: prior.keyLabel,
                    fetchedAt: prior.fetchedAt,
                    isStale: true,
                    errorMessage: error.localizedDescription
                )
            } else {
                apiSnapshots[config.id] = APIUsageSnapshot(
                    id: config.id,
                    name: config.name,
                    shortTag: config.normalizedShortTag,
                    kind: config.kind,
                    currency: config.currency,
                    fetchedAt: fetchTime,
                    isStale: true,
                    errorMessage: error.localizedDescription
                )
            }
        }
    }

    private func applyProviderResult(
        providerID: ProviderID,
        result: Result<ProviderSnapshot, Error>,
        fetchTime: Date
    ) {
        switch result {
        case .success(let snapshot):
            snapshots[providerID] = snapshot
        case .failure(let error):
            if let prior = snapshots[providerID] {
                snapshots[providerID] = ProviderSnapshot(
                    id: prior.id,
                    displayName: prior.displayName,
                    planLabel: prior.planLabel,
                    windows: prior.windows,
                    tokens: prior.tokens,
                    accounts: prior.accounts,
                    fetchedAt: prior.fetchedAt,
                    isStale: true,
                    errorMessage: error.localizedDescription
                )
            } else {
                snapshots[providerID] = ProviderSnapshot(
                    id: providerID,
                    displayName: providerID.defaultDisplayName,
                    planLabel: nil,
                    windows: [],
                    tokens: TokenUsageSummary.emptySeries(endingOn: fetchTime),
                    fetchedAt: fetchTime,
                    isStale: true,
                    errorMessage: error.localizedDescription
                )
            }
        }
    }
}
