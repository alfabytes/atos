import Foundation
import Testing
@testable import TokenUsageCore

private actor SequenceProvider: UsageProvider {
    nonisolated let id: ProviderID
    private var responses: [Result<ProviderSnapshot, Error>]
    private(set) var callCount: Int = 0

    init(id: ProviderID, responses: [Result<ProviderSnapshot, Error>]) {
        self.id = id
        self.responses = responses
    }

    func fetch(now: Date) async -> Result<ProviderSnapshot, Error> {
        callCount += 1
        if !responses.isEmpty {
            return responses.removeFirst()
        }
        return .failure(NSError(domain: "SequenceProvider", code: 1, userInfo: [NSLocalizedDescriptionKey: "exhausted"]))
    }
}

private final class MutableClock: @unchecked Sendable {
    let lock = NSLock()
    var current: Date

    init(_ start: Date) {
        self.current = start
    }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}

@MainActor
@Test func storeDefaultsShowChartsFalseAndPersistsSettings() {
    let suite = "TokenUsageStoreTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let store = UsageStore(providers: [], userDefaults: defaults)
    #expect(store.showCharts == false)
    #expect(store.refreshInterval == .twoMinutes)

    store.showCharts = true
    store.refreshInterval = .fiveMinutes

    let reloaded = UsageStore(providers: [], userDefaults: defaults)
    #expect(reloaded.showCharts == true)
    #expect(reloaded.refreshInterval == .fiveMinutes)
}

@MainActor
@Test func storeIsolatesProviderFailuresAndPreservesStaleSnapshot() async {
    let suite = "TokenUsageStoreTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let t0 = Date(timeIntervalSince1970: 1_796_144_800)
    let geminiSnap1 = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 83, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 48, resetsAt: nil)
        ],
        tokens: .empty,
        fetchedAt: t0,
        isStale: false,
        errorMessage: nil
    )
    let codexSnap1 = ProviderSnapshot(
        id: .codex,
        displayName: "Codex",
        planLabel: "Plus",
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: t0,
        isStale: false,
        errorMessage: nil
    )
    let codexSnap2 = ProviderSnapshot(
        id: .codex,
        displayName: "Codex",
        planLabel: "Plus",
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 95, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: t0.addingTimeInterval(120),
        isStale: false,
        errorMessage: nil
    )

    let geminiProvider = SequenceProvider(
        id: .gemini,
        responses: [
            .success(geminiSnap1),
            .failure(ProcessRunnerError.timedOut(seconds: 15))
        ]
    )
    let codexProvider = SequenceProvider(
        id: .codex,
        responses: [
            .success(codexSnap1),
            .success(codexSnap2)
        ]
    )

    let store = UsageStore(providers: [geminiProvider, codexProvider], userDefaults: defaults)
    await store.refreshAll()

    #expect(store.snapshots[.gemini]?.isStale == false)
    #expect(store.snapshots[.gemini]?.lowestRemainingPercent == 48)
    #expect(store.snapshots[.codex]?.lowestRemainingPercent == 100)

    await store.refreshAll()

    #expect(store.snapshots[.gemini]?.lowestRemainingPercent == 48)
    #expect(store.snapshots[.gemini]?.isStale == true)
    #expect(store.snapshots[.gemini]?.errorMessage != nil)
    #expect(store.snapshots[.codex]?.lowestRemainingPercent == 95)
    #expect(store.snapshots[.codex]?.isStale == false)
}

@MainActor
@Test func storeRefreshIfStaleSkipsRecentAndRefreshesExpired() async {
    let suite = "TokenUsageStoreTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let clock = MutableClock(Date(timeIntervalSince1970: 1_796_144_800))
    let snap = ProviderSnapshot(
        id: .codex,
        displayName: "Codex",
        planLabel: "Plus",
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: clock.now(),
        isStale: false,
        errorMessage: nil
    )
    let provider = SequenceProvider(id: .codex, responses: [.success(snap), .success(snap)])
    let store = UsageStore(providers: [provider], userDefaults: defaults, nowProvider: { clock.now() })

    await store.refreshAll()
    #expect(await provider.callCount == 1)

    clock.advance(by: 10)
    await store.refreshIfStale(thresholdSeconds: 30)
    #expect(await provider.callCount == 1)

    clock.advance(by: 25)
    await store.refreshIfStale(thresholdSeconds: 30)
    #expect(await provider.callCount == 2)
}

private struct DelayedProvider: UsageProvider {
    let id: ProviderID
    let delayNanoseconds: UInt64
    let remainingPercent: Int

    func fetch(now: Date) async -> Result<ProviderSnapshot, Error> {
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return .success(
            ProviderSnapshot(
                id: id,
                displayName: id.defaultDisplayName,
                planLabel: nil,
                windows: [QuotaWindow(kind: .fiveHour, remainingPercent: remainingPercent, resetsAt: nil)],
                tokens: .empty,
                fetchedAt: now,
                isStale: false,
                errorMessage: nil
            )
        )
    }
}

@MainActor
@Test func storePublishesFastProviderImmediatelyWhileSlowProviderRuns() async {
    let suite = "TokenUsageStoreTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let fastCodex = DelayedProvider(id: .codex, delayNanoseconds: 0, remainingPercent: 95)
    let slowGemini = DelayedProvider(id: .gemini, delayNanoseconds: 400_000_000, remainingPercent: 48)
    let store = UsageStore(providers: [slowGemini, fastCodex], userDefaults: defaults)

    let refreshTask = Task { await store.refreshAll() }
    try? await Task.sleep(nanoseconds: 100_000_000)

    #expect(store.snapshots[.codex]?.lowestRemainingPercent == 95)
    #expect(store.snapshots[.gemini] == nil)

    await refreshTask.value
    #expect(store.snapshots[.gemini]?.lowestRemainingPercent == 48)
}

@MainActor
@Test func storePersistsMenuBarPinSelectionAndTogglesCleanly() async {
    let suite = "TokenUsageStorePinTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let geminiSnap = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 98, resetsAt: nil)],
        tokens: .empty,
        accounts: [
            AccountQuotaSnapshot(
                id: "antigravity_alf",
                displayName: "alf",
                windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 98, resetsAt: nil)],
                tokens: .empty
            ),
            AccountQuotaSnapshot(
                id: "antigravity_ayb",
                displayName: "ayb",
                windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: nil)],
                tokens: .empty
            )
        ],
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    let codexSnap = ProviderSnapshot(
        id: .codex,
        displayName: "Codex",
        planLabel: "Plus",
        windows: [QuotaWindow(kind: .weekly, remainingPercent: 26, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )

    let store = UsageStore(
        providers: [
            SequenceProvider(id: .gemini, responses: [.success(geminiSnap)]),
            SequenceProvider(id: .codex, responses: [.success(codexSnap)])
        ],
        userDefaults: defaults
    )
    await store.refreshAll()

    let alf = MenuBarItemID.account(provider: .gemini, accountID: "antigravity_alf")
    let ayb = MenuBarItemID.account(provider: .gemini, accountID: "antigravity_ayb")
    let codex = MenuBarItemID.provider(.codex)

    #expect(store.menuBarSelection.isCustomized == false)
    #expect(store.isPinnedToMenuBar(alf) == true)
    #expect(store.isPinnedToMenuBar(ayb) == false)
    #expect(store.isPinnedToMenuBar(codex) == true)

    store.toggleMenuBarPin(ayb)
    store.toggleMenuBarPin(codex)
    #expect(store.menuBarSelection.isCustomized == true)
    #expect(store.isPinnedToMenuBar(alf) == true)
    #expect(store.isPinnedToMenuBar(ayb) == true)
    #expect(store.isPinnedToMenuBar(codex) == false)

    let reloaded = UsageStore(providers: [], userDefaults: defaults)
    #expect(reloaded.menuBarSelection == store.menuBarSelection)
}

@MainActor
@Test func storeFallsBackToDefaultMenuBarSelectionOnCorruptDefaultsData() {
    let suite = "TokenUsageStoreCorruptPinTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    defaults.set(Data("not-valid-json".utf8), forKey: UsageStore.menuBarSelectionKey)
    let store = UsageStore(providers: [], userDefaults: defaults)
    #expect(store.menuBarSelection == .defaultSelection)
}
