import Foundation
import Testing
@testable import TokenUsageCore

@Test func openRouterKeyParserExtractsLimitAndSpendWindows() throws {
    let json = """
    {
      "data": {
        "label": "sk-or-v1-abc",
        "name": "Agent Key",
        "limit": 20.0,
        "limit_remaining": 12.4,
        "limit_reset": "monthly",
        "usage": 7.6,
        "usage_daily": 0.42,
        "usage_weekly": 3.15,
        "usage_monthly": 7.6,
        "is_free_tier": false
      }
    }
    """.data(using: .utf8)!

    let config = APIProviderConfig.openRouterPreset()
    let now = Date(timeIntervalSince1970: 1_796_150_000)
    let snap = try OpenRouterProvider.parseKeyResponse(data: json, config: config, now: now)

    #expect(snap.remainingCredits == 12.4)
    #expect(snap.totalLimit == 20.0)
    #expect(snap.remainingPercent == 62)
    #expect(snap.health == .healthy)
    #expect(snap.todaySpend == 0.42)
    #expect(snap.sevenDaySpend == 3.15)
    #expect(snap.thirtyDaySpend == 7.6)
    #expect(snap.totalSpend == 7.6)
    #expect(snap.limitResetLabel == "monthly")
    #expect(snap.keyLabel == "Agent Key")
}

@Test func openRouterKeyParserHandlesUncappedKeyAndCriticalHealth() throws {
    let uncappedJSON = """
    {
      "data": {
        "limit": null,
        "limit_remaining": null,
        "usage": 4.2,
        "usage_daily": 0.15,
        "usage_weekly": 1.1,
        "usage_monthly": 4.2
      }
    }
    """.data(using: .utf8)!

    let config = APIProviderConfig.openRouterPreset()
    let now = Date(timeIntervalSince1970: 1_796_150_000)
    let uncapped = try OpenRouterProvider.parseKeyResponse(data: uncappedJSON, config: config, now: now)
    #expect(uncapped.remainingCredits == nil)
    #expect(uncapped.totalLimit == nil)
    #expect(uncapped.remainingPercent == nil)
    #expect(uncapped.health == .healthy)
    #expect(uncapped.todaySpend == 0.15)

    let lowJSON = """
    {
      "data": {
        "limit": 10.0,
        "limit_remaining": 1.5,
        "usage": 8.5
      }
    }
    """.data(using: .utf8)!
    let low = try OpenRouterProvider.parseKeyResponse(data: lowJSON, config: config, now: now)
    #expect(low.remainingPercent == 15)
    #expect(low.health == .critical)
}

@Test func openRouterFetchFallsBackToCreditsEndpointForProvisioningKey() async {
    let config = APIProviderConfig.openRouterPreset()
    let now = Date(timeIntervalSince1970: 1_796_150_000)

    let result = await OpenRouterProvider.fetch(
        config: config,
        apiKey: "sk-or-mgmt-123",
        environment: [:],
        now: now,
        fetcher: { request in
            let url = request.url!
            if url.path == "/api/v1/key" {
                let res = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!
                return (Data(), res)
            }
            let credits = """
            {"data":{"total_credits":50.0,"total_usage":30.0}}
            """.data(using: .utf8)!
            let res = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (credits, res)
        }
    )

    guard case .success(let snap) = result else {
        Issue.record("Expected credits fallback success, got \(result)")
        return
    }
    #expect(snap.remainingCredits == 20.0)
    #expect(snap.totalLimit == 50.0)
    #expect(snap.totalSpend == 30.0)
    #expect(snap.remainingPercent == 40)
    #expect(snap.health == .warning)
}

@Test func openRouterFetchUsesEnvironmentFallbackWhenKeychainEmpty() async {
    let config = APIProviderConfig.openRouterPreset()
    let result = await OpenRouterProvider.fetch(
        config: config,
        apiKey: nil,
        environment: ["OPENROUTER_API_KEY": "sk-or-env-999"],
        now: Date(),
        fetcher: { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-env-999")
            let body = #"{"data":{"limit":10,"limit_remaining":8,"usage_daily":0.5}}"#.data(using: .utf8)!
            let res = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (body, res)
        }
    )

    guard case .success(let snap) = result else {
        Issue.record("Expected env key success, got \(result)")
        return
    }
    #expect(snap.remainingCredits == 8.0)
}

@Test func jsonPathExtractorSupportsNestedObjectsArraysStringsAndSkipsBools() throws {
    let payload = """
    {
      "ok": true,
      "data": {
        "balance": "85000",
        "limit": 100000,
        "wallets": [
          {"today": 12500.0}
        ]
      }
    }
    """.data(using: .utf8)!
    let root = try JSONSerialization.jsonObject(with: payload)

    #expect(JSONPathExtractor.extractDouble(from: root, path: "data.balance") == 85_000)
    #expect(JSONPathExtractor.extractDouble(from: root, path: "data.limit") == 100_000)
    #expect(JSONPathExtractor.extractDouble(from: root, path: "data.wallets.0.today") == 12_500)
    #expect(JSONPathExtractor.extractDouble(from: root, path: "ok") == nil)
    #expect(JSONPathExtractor.extractDouble(from: root, path: "data.missing") == nil)
}

@Test func customAPIProviderParsesNusaRouterIDRPayload() async {
    var config = APIProviderConfig.nusaRouterPreset()
    config.endpointURLString = "https://example.nusarouter.test/api/balance"

    let result = await CustomAPIUsageProvider.fetch(
        config: config,
        apiKey: "nr-secret",
        now: Date(),
        fetcher: { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer nr-secret")
            let body = """
            {"data":{"balance":85000,"limit":200000,"usage_daily":12000}}
            """.data(using: .utf8)!
            let res = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (body, res)
        }
    )

    guard case .success(let snap) = result else {
        Issue.record("Expected custom API success, got \(result)")
        return
    }
    #expect(snap.currency == .idr)
    #expect(snap.remainingCredits == 85_000)
    #expect(snap.totalLimit == 200_000)
    #expect(snap.remainingPercent == 43)
    #expect(snap.health == .warning)
    #expect(snap.todaySpend == 12_000)
}

@Test func currencyAndMenuBarAPIFormattingCoversUSDAndIDR() {
    #expect(UsageFormatters.formatCurrency(12.4, currency: .usd) == "$12.40")
    #expect(UsageFormatters.formatCurrency(0.004, currency: .usd) == "$0.004")
    #expect(UsageFormatters.formatCurrency(1500, currency: .usd, compactForMenuBar: true) == "$1.5k")

    #expect(UsageFormatters.formatCurrency(85_000, currency: .idr) == "Rp 85.000")
    #expect(UsageFormatters.formatCurrency(1_250_000, currency: .idr) == "Rp 1.250.000")
    #expect(UsageFormatters.formatCurrency(85_000, currency: .idr, compactForMenuBar: true) == "Rp85k")
    #expect(UsageFormatters.formatCurrency(1_200_000, currency: .idr, compactForMenuBar: true) == "Rp1.2M")

    let config = APIProviderConfig.openRouterPreset(pinToMenuBar: true)
    let uncappedSnap = APIUsageSnapshot(
        id: config.id,
        name: "OpenRouter",
        shortTag: "OR",
        kind: .openRouter,
        currency: .usd,
        todaySpend: 0.42,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let seg = UsageFormatters.menuBarAPISegment(config: config, snapshot: uncappedSnap)
    #expect(seg.shortTag == "OR")
    #expect(seg.valueText == "$0.42")
    #expect(seg.health == .healthy)

    let accessibility = UsageFormatters.menuBarAccessibilityLabel(
        snapshots: [:],
        pinnedAPISegments: [seg]
    )
    #expect(accessibility.contains("OR $0.42"))
}

private actor FailureToggle {
    var shouldFail = false
    func setShouldFail(_ value: Bool) {
        shouldFail = value
    }
}

@MainActor
@Test func usageStorePersistsAPIConfigsSecretsPinsAndStaleSnapshots() async {
    let suite = "TokenUsageAPIStoreTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let secrets = InMemorySecretStore()
    let toggle = FailureToggle()

    let fetcher: HTTPDataFetcher = { request in
        if await toggle.shouldFail {
            throw NSError(domain: "Network", code: -1009, userInfo: [NSLocalizedDescriptionKey: "Offline"])
        }
        let body = #"{"data":{"limit":20,"limit_remaining":15,"usage_daily":1.25}}"#.data(using: .utf8)!
        let res = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (body, res)
    }

    let store = UsageStore(
        providers: [],
        userDefaults: defaults,
        secretStore: secrets,
        httpFetcher: fetcher
    )

    let config = APIProviderConfig.openRouterPreset(pinToMenuBar: false)
    await store.upsertAPIProvider(config, secretUpdate: .set("sk-or-test-key"))

    #expect(store.apiConfigs.count == 1)
    #expect(store.hasStoredAPIKey(for: config.id))
    #expect(store.apiSnapshots[config.id]?.remainingCredits == 15.0)
    #expect(store.pinnedAPISegments.isEmpty)

    store.togglePinAPIProvider(id: config.id)
    #expect(store.pinnedAPISegments.count == 1)
    #expect(store.pinnedAPISegments.first?.valueText == "$15.00")

    await toggle.setShouldFail(true)

    await store.refreshAll()
    #expect(store.apiSnapshots[config.id]?.isStale == true)
    #expect(store.apiSnapshots[config.id]?.remainingCredits == 15.0)
    #expect(store.apiSnapshots[config.id]?.errorMessage == "Offline")

    // Reload from defaults and verify config + pin persisted.
    let reloaded = UsageStore(
        providers: [],
        userDefaults: defaults,
        secretStore: secrets,
        httpFetcher: fetcher
    )
    #expect(reloaded.apiConfigs.count == 1)
    #expect(reloaded.apiConfigs.first?.pinToMenuBar == true)
    #expect(reloaded.hasStoredAPIKey(for: config.id))

    reloaded.removeAPIProvider(id: config.id)
    #expect(reloaded.apiConfigs.isEmpty)
    #expect(!reloaded.hasStoredAPIKey(for: config.id))
}

@MainActor
@Test func usageStoreDisablesAPIProvidersWhenFlagIsFalse() async {
    let suite = "TokenUsageAPIDisabledTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let config = APIProviderConfig.openRouterPreset(pinToMenuBar: true)
    if let encoded = try? JSONEncoder().encode([config]) {
        defaults.set(encoded, forKey: UsageStore.apiConfigsKey)
    }

    let requestCounter = FailureToggle()
    let store = UsageStore(
        providers: [],
        userDefaults: defaults,
        secretStore: InMemorySecretStore(initial: [config.id.uuidString: "sk-or-secret"]),
        httpFetcher: { request in
            await requestCounter.setShouldFail(true)
            let res = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(), res)
        },
        enableAPIProviders: false
    )

    await store.refreshAll()

    #expect(store.isAPIProvidersEnabled == false)
    #expect(store.pinnedAPISegments.isEmpty)
    #expect(store.apiSnapshots.isEmpty)
    #expect(await requestCounter.shouldFail == false)
}
