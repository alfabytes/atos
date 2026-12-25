# Inline Menu Bar Pinning & Profile Labels Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let users pin or unpin individual `agy` accounts and single-account providers inline inside ATOS's popover, default to Codex plus the first working `agy` account on first run, and display pinned `agy` profile names cleanly in the macOS menu bar.

**Architecture:** Introduce an explicit `MenuBarItemID` + `MenuBarPinSelection` model and pure `UsageFormatters.menuBarColumns(snapshots:selection:)` resolver in `TokenUsageCore` so defaults, multi-pin, zero-pin fallback, and profile label truncation are unit-tested without AppKit. Persist selection in `UsageStore` (`UserDefaults`), subscribe `AppDelegate` to selection changes, render profile labels (and an empty-selection fallback icon) in `MenuBarStatusRenderer`, and add inline pin buttons to `ProviderSectionView` outside the expand/collapse button.

**Tech Stack:** Swift 6.0, SwiftUI, AppKit (`NSStatusItem`, `NSImage`, `CoreGraphics`), Combine, Swift Testing (`import Testing`).

**Spec:** [docs/superpowers/specs/2026-12-25-menubar-account-pinning-design.md](file:///Users/tentanganakbahagia/Documents/Mine/atos/docs/superpowers/specs/2026-12-25-menubar-account-pinning-design.md)

## Global Constraints

- Native macOS 14.0+ AppKit + SwiftUI, Swift 6 strict concurrency (`Sendable`, `@MainActor`), zero external dependencies.
- Inline pin controls live directly on `agy` account cards and single-account provider headers — do not add menu bar toggles inside the `⋯` menu.
- Popover width remains `332pt` (with API providers disabled), so inline pin buttons must be compact icon-only controls with tooltips.
- Clicking a pin button must never toggle the provider's expand/collapse breakdown.
- Unpinning every provider/account must render a compact fallback menu bar icon so the popover remains reachable.

## Review Focus

- **First-run default when first `agy` account errors:** If account 0 has empty windows (errored) and account 1 works, default selection must pick the first working account (`account 1`), falling back to account 0 only when no account has windows.
- **Startup before first refresh (`snapshots == [:]`) with customized pins:** Customized account pins (e.g., `gemini:antigravity_alf`) should keep a Gemini placeholder visible while loading instead of disappearing, while unpinning Gemini completely (`codex` only) must keep Gemini hidden on startup.
- **Multi-account shrinking to 1 account or disappearing account ID:** A previously pinned `gemini:antigravity_alf` must stay pinned (with its profile label) if the other accounts are removed leaving only `alf`, and a removed/unknown pinned account ID must be ignored without ghost columns.
- **Pinned account with temporary quota error:** An explicitly pinned `agy` account whose latest fetch failed (`windows == []`, `errorMessage != nil`) must still appear in the menu bar with its profile label and `5h --` / `7d --` instead of silently vanishing.
- **Long/whitespace profile names and zero-pin empty state:** Names longer than 10 characters truncate cleanly with `…`, whitespace-only names resolve to `nil`, and zero pinned items produce empty columns plus `"ATOS — no providers pinned"` accessibility text.

---

## File Structure

- **Create:** `Sources/TokenUsageCore/Models/MenuBarSelection.swift` — `MenuBarItemID`, `MenuBarPinSelection`, and `MenuBarColumn` models with default resolution and toggle logic.
- **Modify:** `Sources/TokenUsageCore/Formatting/UsageFormatters.swift` — add `profileLabel: String? = nil` to `MenuBarDualSegment`, add `formatProfileLabel(_:maxLength:)`, `menuBarColumns(snapshots:selection:)`, and selection-aware `menuBarAccessibilityLabel(snapshots:selection:pinnedAPISegments:)`.
- **Create:** `Tests/TokenUsageCoreTests/MenuBarSelectionTests.swift` — Swift Testing suite covering all selection, default, fallback, truncation, and accessibility cases.
- **Modify:** `Sources/TokenUsageCore/Store/UsageStore.swift` — add `menuBarSelectionKey`, `@Published private(set) var menuBarSelection`, `isPinnedToMenuBar(_:)`, `toggleMenuBarPin(_:)`, and `UserDefaults` persistence.
- **Modify:** `Tests/TokenUsageCoreTests/UsageStoreTests.swift` — unit tests for `UsageStore` pin toggling, persistence, and corrupt-data fallback.
- **Modify:** `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift` — render selection-resolved columns, inline `profileLabel` beside the logo, and a compact fallback icon when zero items are pinned.
- **Modify:** `Sources/TokenUsage/App/TokenUsageApp.swift` — subscribe to `store.$menuBarSelection` and pass `store.menuBarSelection` into `MenuBarStatusRenderer` and `UsageFormatters.menuBarAccessibilityLabel`.
- **Modify:** `Sources/TokenUsage/Views/ProviderSectionView.swift` — add compact `MenuBarPinButton` inline on `AccountQuotaCardView` and on single-account provider headers (isolated from expand/collapse button).

---

### Task 1: `MenuBarSelection` Models & Pure Column/Accessibility Resolution

**Files:**
- Create: `Sources/TokenUsageCore/Models/MenuBarSelection.swift`
- Modify: `Sources/TokenUsageCore/Formatting/UsageFormatters.swift`
- Test: `Tests/TokenUsageCoreTests/MenuBarSelectionTests.swift`

**Interfaces:**
- Consumes: `ProviderID`, `ProviderSnapshot`, `AccountQuotaSnapshot`, `QuotaWindow`, `MenuBarDualSegment`, `MenuBarAPISegment`.
- Produces:
  - `MenuBarItemID` (`case provider(ProviderID)`, `case account(provider: ProviderID, accountID: String)`, `var storageKey: String`, `init?(storageKey: String)`)
  - `MenuBarPinSelection` (`var isCustomized: Bool`, `var pinnedItemKeys: Set<String>`, `static let defaultSelection: MenuBarPinSelection`, `func effectivePinnedKeys(for snapshots: [ProviderID: ProviderSnapshot]) -> Set<String>`, `func isPinned(_ item: MenuBarItemID, snapshots: [ProviderID: ProviderSnapshot]) -> Bool`, `mutating func toggle(_ item: MenuBarItemID, snapshots: [ProviderID: ProviderSnapshot])`)
  - `MenuBarColumn` (`let providerID: ProviderID`, `let segments: [MenuBarDualSegment]`)
  - `MenuBarDualSegment.profileLabel: String?` (default `nil` in `init`)
  - `UsageFormatters.formatProfileLabel(_ rawName: String, maxLength: Int = 10) -> String?`
  - `UsageFormatters.menuBarColumns(snapshots: [ProviderID: ProviderSnapshot], selection: MenuBarPinSelection) -> [MenuBarColumn]`
  - `UsageFormatters.menuBarAccessibilityLabel(snapshots: [ProviderID: ProviderSnapshot], selection: MenuBarPinSelection, pinnedAPISegments: [MenuBarAPISegment] = []) -> String`

- [ ] **Step 1: Write failing unit tests in `Tests/TokenUsageCoreTests/MenuBarSelectionTests.swift`**

```swift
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
```

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --disable-xctest --enable-swift-testing --filter MenuBarSelection`
Expected: FAIL with compiler errors (`cannot find 'MenuBarItemID' in scope`, `cannot find 'MenuBarPinSelection' in scope`).

- [ ] **Step 3: Create `Sources/TokenUsageCore/Models/MenuBarSelection.swift`**

Implement:
- `public enum MenuBarItemID: Sendable, Hashable, Codable` with `.provider(ProviderID)` and `.account(provider: ProviderID, accountID: String)`, `storageKey`, and `init?(storageKey:)`.
- `public struct MenuBarPinSelection: Sendable, Equatable, Codable` with `isCustomized`, `pinnedItemKeys`, `defaultSelection`, `effectivePinnedKeys(for:)`, `isPinned(_:snapshots:)`, and `toggle(_:snapshots:)`.
  - In `isPinned(_:snapshots:)`: for `.provider(providerID)`, if `let snapshot = snapshots[providerID], snapshot.accounts.count == 1`, also treat the item as pinned when `effectivePinnedKeys` contains `.account(provider: providerID, accountID: snapshot.accounts[0].id).storageKey` (matching the multi-to-single shrink behavior). When toggling `.provider(providerID)` off in that case, remove both the provider key and that single account's key so the toggle always flips cleanly.
- `public struct MenuBarColumn: Sendable, Equatable` with `providerID: ProviderID` and `segments: [MenuBarDualSegment]`.

- [ ] **Step 4: Update `Sources/TokenUsageCore/Formatting/UsageFormatters.swift`**

Add:
- `public let profileLabel: String?` to `MenuBarDualSegment` (with default `profileLabel: String? = nil` in `init` so existing callers remain unbroken).
- Optional `profileLabel: String? = nil` parameter on `menuBarDualSegment(windows:profileLabel:)`.
- `public static func formatProfileLabel(_ rawName: String, maxLength: Int = 10) -> String?`.
- `public static func menuBarColumns(snapshots: [ProviderID: ProviderSnapshot], selection: MenuBarPinSelection) -> [MenuBarColumn]` following the exact rules tested in Step 1:
  - Multi-account (`snapshot.accounts.count > 1`): filter `snapshot.accounts` by `effectiveKeys`, preserving snapshot order, formatting `profileLabel` via `formatProfileLabel(account.displayName)`.
  - Single-account T3 snapshot (`snapshot.accounts.count == 1`): match either `.provider(providerID)` or `.account(provider: providerID, accountID: only.id)` and include `formatProfileLabel(only.displayName)`.
  - Non-account snapshot (`snapshot.accounts.isEmpty`): match `.provider(providerID)` with `profileLabel: nil`.
  - Unloaded (`snapshots[providerID] == nil`): match `.provider(providerID)` OR any key in `effectiveKeys` starting with `"\(providerID.rawValue):"` (placeholder unavailable segment).
- `public static func menuBarAccessibilityLabel(snapshots: [ProviderID: ProviderSnapshot], selection: MenuBarPinSelection, pinnedAPISegments: [MenuBarAPISegment] = []) -> String`.

- [ ] **Step 5: Run tests to verify pass**

Run: `swift test --disable-xctest --enable-swift-testing`
Expected: PASS (all existing 52 tests + 5 new `MenuBarSelectionTests` = 57 tests passing).

- [ ] **Step 6: Commit**

```bash
git add Sources/TokenUsageCore/Models/MenuBarSelection.swift Sources/TokenUsageCore/Formatting/UsageFormatters.swift Tests/TokenUsageCoreTests/MenuBarSelectionTests.swift
git commit -m "feat(core): add MenuBarPinSelection model and selection-aware menu bar formatting"
```

---

### Task 2: `UsageStore` Menu Bar Pin Persistence & Toggle API

**Files:**
- Modify: `Sources/TokenUsageCore/Store/UsageStore.swift`
- Test: `Tests/TokenUsageCoreTests/UsageStoreTests.swift`

**Interfaces:**
- Consumes: `MenuBarItemID`, `MenuBarPinSelection` from Task 1.
- Produces:
  - `UsageStore.menuBarSelectionKey: String` (`"menuBarPinSelection"`)
  - `@Published public private(set) var menuBarSelection: MenuBarPinSelection`
  - `public func isPinnedToMenuBar(_ item: MenuBarItemID) -> Bool`
  - `public func toggleMenuBarPin(_ item: MenuBarItemID)`

- [ ] **Step 1: Write failing tests in `Tests/TokenUsageCoreTests/UsageStoreTests.swift`**

Append two tests to `Tests/TokenUsageCoreTests/UsageStoreTests.swift`:
```swift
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
```

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --disable-xctest --enable-swift-testing --filter storePersistsMenuBarPinSelection`
Expected: FAIL with compiler error (`value of type 'UsageStore' has no member 'menuBarSelection'`).

- [ ] **Step 3: Implement menu bar pin state and persistence in `Sources/TokenUsageCore/Store/UsageStore.swift`**

- Add `public static let menuBarSelectionKey = "menuBarPinSelection"`.
- Add `@Published public private(set) var menuBarSelection: MenuBarPinSelection`.
- Decode `MenuBarPinSelection` from `userDefaults.data(forKey: Self.menuBarSelectionKey)` in `init`, falling back to `.defaultSelection`.
- Add `public func isPinnedToMenuBar(_ item: MenuBarItemID) -> Bool` delegating to `menuBarSelection.isPinned(item, snapshots: snapshots)`.
- Add `public func toggleMenuBarPin(_ item: MenuBarItemID)` mutating `menuBarSelection.toggle(item, snapshots: snapshots)` and encoding to `userDefaults`.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --disable-xctest --enable-swift-testing`
Expected: PASS (59 tests passing).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Store/UsageStore.swift Tests/TokenUsageCoreTests/UsageStoreTests.swift
git commit -m "feat(core): persist menu bar pin selection in UsageStore"
```

---

### Task 3: Menu Bar Profile Label Rendering, Empty Fallback Icon & `AppDelegate` Subscription

**Files:**
- Modify: `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift`
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift`

**Interfaces:**
- Consumes: `MenuBarPinSelection`, `MenuBarColumn`, `MenuBarDualSegment.profileLabel`, `UsageFormatters.menuBarColumns(snapshots:selection:)`, `UsageFormatters.menuBarAccessibilityLabel(snapshots:selection:pinnedAPISegments:)`, `UsageStore.$menuBarSelection`.
- Produces:
  - `MenuBarStatusRenderer.renderImage(snapshots: [ProviderID: ProviderSnapshot], selection: MenuBarPinSelection = .defaultSelection, apiSegments: [MenuBarAPISegment] = []) -> NSImage`

- [ ] **Step 1: Update `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift`**

- Update `renderImage` signature to accept `selection: MenuBarPinSelection = .defaultSelection`.
- Resolve `columns = UsageFormatters.menuBarColumns(snapshots: snapshots, selection: selection)`.
- If `columns.isEmpty && apiSegments.isEmpty`, render a compact `22x22` fallback icon (e.g., a crisp monochrome gauge/dial or 4-point spark drawn cleanly with `NSColor.labelColor.cgColor` inside a centered `14x14` rect) so the status item remains visible and clickable when everything is unpinned.
- Add `profileLabelFont = NSFont.systemFont(ofSize: 9.5, weight: .medium)` and `profileLabelGap: CGFloat = 4`.
- In `MeasuredDualSegment`, measure optional `profileLabel` width/height; include `labelWidth + profileLabelGap` in the segment's width when present.
- When drawing each segment, if `profileLabel` is present, draw it vertically centered (`y = (bounds.height - labelHeight) / 2.0`) in `resolvedLabel.withAlphaComponent(0.88)` before advancing `cursorX` to draw the stacked `5h` / `7d` lines.
- Only draw inter-column dividers before `apiSpecs` when `!specs.isEmpty` or `apiIdx > 0` (so pinned API segments don't get a leading divider if all subscription providers are unpinned).

- [ ] **Step 2: Update `Sources/TokenUsage/App/TokenUsageApp.swift`**

- Change `Publishers.CombineLatest3(store.$snapshots, store.$apiSnapshots, store.$apiConfigs)` to `Publishers.CombineLatest4(store.$snapshots, store.$apiSnapshots, store.$apiConfigs, store.$menuBarSelection)`.
- Pass `selection: store.menuBarSelection` into `updateStatusBarTitle` / `updateStatusBarButton`, forwarding it to `MenuBarStatusRenderer.renderImage(snapshots:selection:apiSegments:)` and `UsageFormatters.menuBarAccessibilityLabel(snapshots:selection:pinnedAPISegments:)`.

- [ ] **Step 3: Build the app target to verify compilation**

Run: `swift build`
Expected: `Build complete!` with zero errors.

- [ ] **Step 4: Commit**

```bash
git add Sources/TokenUsage/Views/MenuBarStatusRenderer.swift Sources/TokenUsage/App/TokenUsageApp.swift
git commit -m "feat(ui): render pinned menu bar columns with profile labels and empty fallback icon"
```

---

### Task 4: Inline Pin Controls in `ProviderSectionView` & Live Bundle Verification

**Files:**
- Modify: `Sources/TokenUsage/Views/ProviderSectionView.swift`

**Interfaces:**
- Consumes: `UsageStore.isPinnedToMenuBar(_:)`, `UsageStore.toggleMenuBarPin(_:)`, `MenuBarItemID`.
- Produces: Inline pin toggles on `AccountQuotaCardView` (when multi-account) and on single-account provider headers (Codex, or single-account Gemini), isolated from expand/collapse clicks.

- [ ] **Step 1: Add compact `MenuBarPinButton` and wire inline pins in `Sources/TokenUsage/Views/ProviderSectionView.swift`**

- Create a private `MenuBarPinButton: View` taking `isPinned: Bool`, `itemName: String`, `action: () -> Void`:
  - Renders `Image(systemName: isPinned ? "pin.fill" : "pin")` at `font(.system(size: 10, weight: .medium))` in a `20x20` hit area with a subtle rounded background/stroke tinted green when pinned (`Color.green` foreground, `Color.green.opacity(0.14)` fill, `Color.green.opacity(0.32)` stroke) and subtle hover highlight when unpinned (`.secondary` hovered, `.tertiary` at rest).
  - Applies `.buttonStyle(.plain)`, `.focusEffectDisabled()`, `.help(isPinned ? "Unpin \(itemName) from menu bar" : "Pin \(itemName) to menu bar")`, and `.accessibilityLabel(isPinned ? "Unpin \(itemName) from menu bar" : "Pin \(itemName) to menu bar")`.
- Update `ProviderSectionView`'s header row:
  - Wrap the header in an outer `HStack(spacing: 6)`:
    - Left `Button` (toggles `store.toggleExpanded(providerID)` with `Self.disclosureAnimation`): logo, title, stale warning icon, `Spacer()`, and optional compact charts token summary.
    - When `!(snapshot?.accounts.count ?? 0 > 1)`: inline `MenuBarPinButton` toggling `.provider(providerID)` (outside the expand button so clicking pin never expands/collapses).
    - Right chevron `Button` (also toggles `store.toggleExpanded(providerID)` with `Self.disclosureAnimation`): rotating `chevron.down` aligned consistently at the trailing edge across both Gemini Models and Codex.
- Update `AccountQuotaCardView`:
  - Accept `isPinned: Bool` and `onTogglePin: () -> Void`.
  - Render `MenuBarPinButton(isPinned: isPinned, itemName: account.displayName, action: onTogglePin)` at the trailing edge of the card header `HStack`.
  - Pass `store.isPinnedToMenuBar(.account(provider: providerID, accountID: account.id))` and `{ store.toggleMenuBarPin(.account(provider: providerID, accountID: account.id)) }` from `ProviderSectionView`.

- [ ] **Step 2: Run full unit test suite and build/sign release `.app` bundle**

Run: `swift test --disable-xctest --enable-swift-testing && ./scripts/bundle.sh && codesign --verify --deep --strict build/ATOS.app`
Expected: All 59 unit tests pass, `build/ATOS.app` builds cleanly, and `codesign --verify` exits 0.

- [ ] **Step 3: Commit**

```bash
git add Sources/TokenUsage/Views/ProviderSectionView.swift
git commit -m "feat(ui): add inline menu bar pin buttons to account cards and provider headers"
```
