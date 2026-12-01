import Combine
import Foundation

@MainActor
public final class UsageStore: ObservableObject {
    public static let showChartsKey = "showCharts"
    public static let refreshIntervalKey = "refreshIntervalSeconds"

    @Published public private(set) var snapshots: [ProviderID: ProviderSnapshot] = [:]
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

    private let providers: [any UsageProvider]
    private let userDefaults: UserDefaults
    private let nowProvider: @Sendable () -> Date

    private var refreshTask: Task<Void, Never>?
    private var autoRefreshTimerTask: Task<Void, Never>?
    private var countdownTimerTask: Task<Void, Never>?
    private var timersRunning = false

    public init(
        providers: [any UsageProvider],
        userDefaults: UserDefaults = .standard,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.providers = providers
        self.userDefaults = userDefaults
        self.nowProvider = nowProvider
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

        let currentProviders = providers
        let results: [(ProviderID, Result<ProviderSnapshot, Error>)] = await withTaskGroup(
            of: (ProviderID, Result<ProviderSnapshot, Error>).self
        ) { group in
            for provider in currentProviders {
                group.addTask {
                    let result = await provider.fetch(now: fetchTime)
                    return (provider.id, result)
                }
            }
            var collected: [(ProviderID, Result<ProviderSnapshot, Error>)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        for (providerID, result) in results {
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

        lastUpdatedAt = nowProvider()
        countdownNow = lastUpdatedAt ?? fetchTime
        isRefreshing = false
    }
}
