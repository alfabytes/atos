import Foundation
import Testing
@testable import TokenUsageCore

private func makeAccount(
    id: String,
    name: String,
    fiveHour: Int? = 90,
    weekly: Int? = 80,
    error: String? = nil
) -> AccountQuotaSnapshot {
    var windows: [QuotaWindow] = []
    if let fiveHour { windows.append(QuotaWindow(kind: .fiveHour, remainingPercent: fiveHour, resetsAt: nil)) }
    if let weekly { windows.append(QuotaWindow(kind: .weekly, remainingPercent: weekly, resetsAt: nil)) }
    return AccountQuotaSnapshot(id: id, displayName: name, windows: windows, tokens: .empty, errorMessage: error)
}

@Test func menuBarItemIDRoundTripsStorageKeys() {
    let codex = MenuBarItemID.provider(.codex)
    #expect(codex.storageKey == "codex")
    #expect(MenuBarItemID(storageKey: "codex") == codex)

    let acc = MenuBarItemID.account(provider: .gemini, accountID: "antigravity_alf")
    #expect(acc.storageKey == "gemini:antigravity_alf")
    #expect(MenuBarItemID(storageKey: "gemini:antigravity_alf") == acc)

    #expect(MenuBarItemID(storageKey: "unknown") == nil)
    #expect(MenuBarItemID(storageKey: "gemini:") == nil)
}

@Test func defaultSelectionPicksFirstWorkingGeminiAccountPlusCodex() {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let gemini = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 85, resetsAt: nil)],
        tokens: .empty,
        accounts: [
            makeAccount(id: "antigravity_broken", name: "broken", fiveHour: nil, weekly: nil, error: "Not logged in"),
            makeAccount(id: "antigravity_alf", name: "alf", fiveHour: 85, weekly: 95),
            makeAccount(id: "antigravity_ayb", name: "ayb", fiveHour: 100, weekly: 100)
        ],
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    let codex = ProviderSnapshot(
        id: .codex,
        displayName: "Codex",
        planLabel: "Plus",
        windows: [QuotaWindow(kind: .weekly, remainingPercent: 26, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    let snapshots: [ProviderID: ProviderSnapshot] = [.gemini: gemini, .codex: codex]
    let columns = UsageFormatters.menuBarColumns(snapshots: snapshots, selection: .defaultSelection)

    #expect(columns.count == 2)
    #expect(columns[0].providerID == .gemini)
    #expect(columns[0].segments.count == 1)
    #expect(columns[0].segments[0].profileLabel == "alf")
    #expect(columns[0].segments[0].fiveHourText == "85%")
    #expect(columns[0].segments[0].weeklyText == "95%")
    #expect(columns[1].providerID == .codex)
    #expect(columns[1].segments.count == 1)
    #expect(columns[1].segments[0].profileLabel == nil)
    #expect(columns[1].segments[0].weeklyText == "26%")
}

@Test func customizedSelectionSupportsMultiPinErroredAccountAndZeroPinFallback() {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let gemini = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 98, resetsAt: nil)],
        tokens: .empty,
        accounts: [
            makeAccount(id: "antigravity_alf", name: "alf", fiveHour: 98, weekly: 99),
            makeAccount(id: "antigravity_ayb", name: "ayb", fiveHour: nil, weekly: nil, error: "Auth expired"),
            makeAccount(id: "antigravity_sascha", name: "sascha", fiveHour: 100, weekly: 100)
        ],
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    let codex = ProviderSnapshot(
        id: .codex,
        displayName: "Codex",
        planLabel: nil,
        windows: [QuotaWindow(kind: .weekly, remainingPercent: 26, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    let snapshots: [ProviderID: ProviderSnapshot] = [.gemini: gemini, .codex: codex]

    var selection = MenuBarPinSelection.defaultSelection
    // Toggle on errored ayb (first toggle materializes alf + codex, then adds ayb)
    selection.toggle(.account(provider: .gemini, accountID: "antigravity_ayb"), snapshots: snapshots)
    let twoPinned = UsageFormatters.menuBarColumns(snapshots: snapshots, selection: selection)
    #expect(twoPinned.count == 2)
    #expect(twoPinned[0].segments.map(\.profileLabel) == ["alf", "ayb"])
    #expect(twoPinned[0].segments[1].fiveHourText == "--")
    #expect(twoPinned[0].segments[1].weeklyText == "--")

    // Unpin all items -> empty columns and fallback accessibility label
    selection.toggle(.account(provider: .gemini, accountID: "antigravity_alf"), snapshots: snapshots)
    selection.toggle(.account(provider: .gemini, accountID: "antigravity_ayb"), snapshots: snapshots)
    selection.toggle(.provider(.codex), snapshots: snapshots)
    #expect(UsageFormatters.menuBarColumns(snapshots: snapshots, selection: selection).isEmpty)
    #expect(
        UsageFormatters.menuBarAccessibilityLabel(snapshots: snapshots, selection: selection)
            == "ATOS — no providers pinned"
    )
}

@Test func startupAndRemovedAccountsHandleEdgeCasesCleanly() {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let alfOnlySelection = MenuBarPinSelection(
        isCustomized: true,
        pinnedItemKeys: [MenuBarItemID.account(provider: .gemini, accountID: "antigravity_alf").storageKey]
    )

    // Before first refresh (snapshots empty), Gemini placeholder stays visible while Codex stays hidden
    let loadingColumns = UsageFormatters.menuBarColumns(snapshots: [:], selection: alfOnlySelection)
    #expect(loadingColumns.count == 1)
    #expect(loadingColumns[0].providerID == .gemini)
    #expect(loadingColumns[0].segments[0].fiveHourText == "--")

    // When multi-account shrinks to 1 matching account, alf stays pinned with its label
    let singleRemaining = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: "alf",
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 70, resetsAt: nil)],
        tokens: .empty,
        accounts: [makeAccount(id: "antigravity_alf", name: "alf", fiveHour: 70, weekly: 88)],
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    let singleColumns = UsageFormatters.menuBarColumns(snapshots: [.gemini: singleRemaining], selection: alfOnlySelection)
    #expect(singleColumns.count == 1)
    #expect(singleColumns[0].segments[0].profileLabel == "alf")
    #expect(singleColumns[0].segments[0].fiveHourText == "70%")

    // When pinned account ID disappears completely, it is ignored cleanly
    let differentAccounts = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 50, resetsAt: nil)],
        tokens: .empty,
        accounts: [
            makeAccount(id: "antigravity_ayb", name: "ayb", fiveHour: 50, weekly: 60),
            makeAccount(id: "antigravity_sascha", name: "sascha", fiveHour: 80, weekly: 90)
        ],
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    #expect(UsageFormatters.menuBarColumns(snapshots: [.gemini: differentAccounts], selection: alfOnlySelection).isEmpty)
}

@Test func profileLabelFormattingAndSelectionAccessibilityLabel() {
    #expect(UsageFormatters.formatProfileLabel("  alf  ") == "alf")
    #expect(UsageFormatters.formatProfileLabel("   ") == nil)
    #expect(UsageFormatters.formatProfileLabel("0123456789") == "0123456789")
    #expect(UsageFormatters.formatProfileLabel("superlongprofile") == "superlong…")

    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let gemini = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [],
        tokens: .empty,
        accounts: [
            makeAccount(id: "antigravity_alf", name: "alf", fiveHour: 98, weekly: 99),
            makeAccount(id: "antigravity_ayb", name: "ayb", fiveHour: 100, weekly: 100)
        ],
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    let selection = MenuBarPinSelection(
        isCustomized: true,
        pinnedItemKeys: [MenuBarItemID.account(provider: .gemini, accountID: "antigravity_alf").storageKey]
    )
    let label = UsageFormatters.menuBarAccessibilityLabel(snapshots: [.gemini: gemini], selection: selection)
    #expect(label == "Gemini Models (alf) 5 hour 98%, weekly 99%")
}

@Test func providerPinTransitionsCleanlyFromNilAndSingleToMultiAccount() {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let codex = ProviderSnapshot(
        id: .codex,
        displayName: "Codex",
        planLabel: nil,
        windows: [QuotaWindow(kind: .weekly, remainingPercent: 26, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    let multiGemini = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 90, resetsAt: nil)],
        tokens: .empty,
        accounts: [
            makeAccount(id: "antigravity_alf", name: "alf", fiveHour: 90, weekly: 95),
            makeAccount(id: "antigravity_ayb", name: "ayb", fiveHour: 100, weekly: 100)
        ],
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )

    // Startup race: user unpins Codex before Gemini finishes loading
    var startupSelection = MenuBarPinSelection.defaultSelection
    startupSelection.toggle(.provider(.codex), snapshots: [.codex: codex])

    let afterLoadSnapshots: [ProviderID: ProviderSnapshot] = [.gemini: multiGemini, .codex: codex]
    let afterLoadColumns = UsageFormatters.menuBarColumns(snapshots: afterLoadSnapshots, selection: startupSelection)
    #expect(afterLoadColumns.count == 1)
    #expect(afterLoadColumns[0].providerID == .gemini)
    #expect(afterLoadColumns[0].segments.map(\.profileLabel) == ["alf"])
    #expect(startupSelection.isPinned(.account(provider: .gemini, accountID: "antigravity_alf"), snapshots: afterLoadSnapshots) == true)

    // Unpinning alf clears the inherited "gemini" key with no orphan left behind
    startupSelection.toggle(.account(provider: .gemini, accountID: "antigravity_alf"), snapshots: afterLoadSnapshots)
    #expect(UsageFormatters.menuBarColumns(snapshots: afterLoadSnapshots, selection: startupSelection).isEmpty)
    #expect(!startupSelection.pinnedItemKeys.contains("gemini"))

    // 1 -> 2 accounts transition: user with 1 agy account unpins Codex, then adds 2nd account
    let singleGemini = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: "alf",
        windows: [QuotaWindow(kind: .fiveHour, remainingPercent: 90, resetsAt: nil)],
        tokens: .empty,
        accounts: [makeAccount(id: "antigravity_alf", name: "alf", fiveHour: 90, weekly: 95)],
        fetchedAt: now,
        isStale: false,
        errorMessage: nil
    )
    var singleSelection = MenuBarPinSelection.defaultSelection
    singleSelection.toggle(.provider(.codex), snapshots: [.gemini: singleGemini, .codex: codex])

    let afterAddingSecond = UsageFormatters.menuBarColumns(snapshots: afterLoadSnapshots, selection: singleSelection)
    #expect(afterAddingSecond.count == 1)
    #expect(afterAddingSecond[0].segments.map(\.profileLabel) == ["alf"])
}

@Test func failedInitialFetchPreservesCustomizedAccountPinPlaceholder() {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    var selection = MenuBarPinSelection(
        isCustomized: true,
        pinnedItemKeys: [MenuBarItemID.account(provider: .gemini, accountID: "antigravity_alf").storageKey]
    )
    let failedInitialGemini = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [],
        tokens: .empty,
        accounts: [],
        fetchedAt: now,
        isStale: true,
        errorMessage: "Timed out"
    )
    let snapshots: [ProviderID: ProviderSnapshot] = [.gemini: failedInitialGemini]

    let columns = UsageFormatters.menuBarColumns(snapshots: snapshots, selection: selection)
    #expect(columns.count == 1)
    #expect(columns[0].providerID == .gemini)
    #expect(columns[0].segments[0].fiveHourText == "--")
    #expect(selection.isPinned(.provider(.gemini), snapshots: snapshots) == true)

    selection.toggle(.provider(.gemini), snapshots: snapshots)
    #expect(UsageFormatters.menuBarColumns(snapshots: snapshots, selection: selection).isEmpty)
}
