# Stacked 2-Line Menu Bar (5h + Weekly) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Display both 5-hour and Weekly (7d) remaining quota percentages for Gemini and Codex in a compact Scaler-style stacked 2-line macOS menu bar item (`[Gemini logo] 5h 71% / 7d 69%  |  [OpenAI logo] 5h 100% / 7d 90%`) with independent per-line health tinting and full dark/light menu bar support.

**Architecture:** Add a pure, unit-tested `MenuBarDualSegment` formatter and accessibility label builder to `TokenUsageCore`, extract a reusable CoreGraphics `ProviderLogoRenderer.drawLogo(for:in:context:)` helper (with cached 24×24 base `CGPath`s), and render the full 22pt-tall stacked menu bar strip inside a dynamic `NSImage(size:flipped:true)` drawing handler assigned to `statusItem.button.image`.

**Tech Stack:** Swift 6.4 (SwiftPM, macOS 14+), `AppKit`, `CoreGraphics`, Swift Testing (`swift test --disable-xctest --enable-swift-testing`). Zero third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-02-menubar-stacked-5h-weekly-design.md`

## Global Constraints

- macOS 14+ (`arm64`), Swift 6, zero third-party dependencies.
- 22pt menu bar image height (`flipped: true`, `isTemplate = false`), dynamic appearance resolution (`NSColor.labelColor`, `.secondaryLabelColor`, `.systemOrange`, `.systemRed`) inside `NSImage(size:flipped:drawingHandler:)`.
- Top line = `5h` remaining %, bottom line = `7d` (weekly) remaining %, each tinted independently by its own `QuotaHealth`.
- Missing 5h window (e.g., Starter tier) renders `5h --` over `7d 32%` so row heights and widths stay stable.
- VoiceOver accessibility label announces both 5h and weekly values per provider.

## Review Focus

1. **Independent health tinting per row** — If `5h` is `48%` (warning/amber) while `7d` is `83%` (healthy), top line must tint amber and bottom line must stay normal label color, and vice versa (pinned in Task 1).
2. **Weekly-only tier & unavailable fallback** — When `.fiveHour` is absent (`Starter` tier) or snapshot is `nil`, `menuBarDualSegment` must return `"--"` + `.unavailable` for the missing window without crashing or collapsing layout (pinned in Task 1).
3. **Light vs. dark menu bar wallpaper legibility** — Drawing inside `NSImage(size:flipped:true) { ... }` with `NSColor.labelColor` / `NSColor.secondaryLabelColor` (resolved at draw time) ensures OpenAI blossom and healthy text flip between white on dark menu bars and black on light menu bars while Gemini stays 4-color RGB (pinned in Task 2).
4. **No width jitter or clipping across 2-digit vs. 3-digit `%`** — Measuring per-provider column width against the wider of the two rows (`max(topWidth, bottomWidth)`) prevents `"100%"` from clipping or overlapping the vertical divider (pinned in Task 2).
5. **Status bar click & popover anchoring preserved** — Assigning `button.image` with `button.imagePosition = .imageOnly` (and empty `attributedTitle`) keeps `NSStatusBarButton`'s native `leftMouseDown` toggle and `NSPopover` anchor intact (pinned in Task 2).

---

## File Structure

- Modify: `Sources/TokenUsageCore/Formatting/UsageFormatters.swift` — Add `MenuBarDualSegment`, `menuBarDualSegment(snapshot:)`, and `menuBarAccessibilityLabel(snapshots:)`.
- Modify: `Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift` — Unit tests for `menuBarDualSegment` and `menuBarAccessibilityLabel`.
- Modify: `Sources/TokenUsage/Views/ProviderLogos.swift` — Cache base 24×24 `CGPath`s and expose `ProviderLogoRenderer.drawLogo(for:in:context:)` (using sRGB for Gemini radial gradients and `NSColor.labelColor` for OpenAI).
- Create: `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift` — `MenuBarStatusRenderer.renderImage(snapshots:)` drawing the 22pt stacked 2-line menu bar item.
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift` — Wire `button.image = MenuBarStatusRenderer.renderImage(snapshots:)` and `UsageFormatters.menuBarAccessibilityLabel(snapshots:)`.

---

### Task 1: Dual-Window Menu Bar Formatter & Accessibility Label in `TokenUsageCore`

**Files:**
- Modify: `Sources/TokenUsageCore/Formatting/UsageFormatters.swift`
- Test: `Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift`

**Interfaces:**
- Consumes: `ProviderID`, `ProviderSnapshot`, `QuotaWindow`, `QuotaWindowKind`, `QuotaHealth`.
- Produces:
  - `public struct MenuBarDualSegment: Sendable, Equatable` (`fiveHourText: String`, `fiveHourHealth: QuotaHealth`, `weeklyText: String`, `weeklyHealth: QuotaHealth`).
  - `UsageFormatters.menuBarDualSegment(snapshot: ProviderSnapshot?) -> MenuBarDualSegment`.
  - `UsageFormatters.menuBarAccessibilityLabel(snapshots: [ProviderID: ProviderSnapshot]) -> String`.

- [ ] **Step 1: Write failing tests in `Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift`**

```swift
@Test func menuBarDualSegmentSplitsFiveHourAndWeeklyWithIndependentHealth() {
    let missing = UsageFormatters.menuBarDualSegment(snapshot: nil)
    #expect(missing == MenuBarDualSegment(
        fiveHourText: "--",
        fiveHourHealth: .unavailable,
        weeklyText: "--",
        weeklyHealth: .unavailable
    ))

    let mixed = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 83, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 48, resetsAt: nil)
        ],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let mixedSeg = UsageFormatters.menuBarDualSegment(snapshot: mixed)
    #expect(mixedSeg.fiveHourText == "48%")
    #expect(mixedSeg.fiveHourHealth == .warning)
    #expect(mixedSeg.weeklyText == "83%")
    #expect(mixedSeg.weeklyHealth == .healthy)

    let weeklyOnly = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .weekly, remainingPercent: 18, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let weeklyOnlySeg = UsageFormatters.menuBarDualSegment(snapshot: weeklyOnly)
    #expect(weeklyOnlySeg.fiveHourText == "--")
    #expect(weeklyOnlySeg.fiveHourHealth == .unavailable)
    #expect(weeklyOnlySeg.weeklyText == "18%")
    #expect(weeklyOnlySeg.weeklyHealth == .critical)
}

@Test func menuBarAccessibilityLabelDescribesBothWindows() {
    let gemini = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 69, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 71, resetsAt: nil)
        ],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let label = UsageFormatters.menuBarAccessibilityLabel(snapshots: [.gemini: gemini])
    #expect(label == "Gemini Models 5 hour 71%, weekly 69%; Codex unavailable")
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --disable-xctest --enable-swift-testing --filter 'menuBarDualSegment|menuBarAccessibilityLabel'`
Expected: FAIL (`cannot find 'MenuBarDualSegment' in scope`).

- [ ] **Step 3: Implement `MenuBarDualSegment`, `menuBarDualSegment(snapshot:)`, and `menuBarAccessibilityLabel(snapshots:)` in `Sources/TokenUsageCore/Formatting/UsageFormatters.swift`**

Look up `.fiveHour` and `.weekly` windows from `snapshot?.windows` independently; format missing windows as `"--"` with `.unavailable`. In `menuBarAccessibilityLabel`, iterate `ProviderID.allCases`: if both windows are unavailable emit `"\(id.defaultDisplayName) unavailable"`; if only weekly is available emit `"\(id.defaultDisplayName) weekly \(seg.weeklyText)"`; if only 5h emit `"\(id.defaultDisplayName) 5 hour \(seg.fiveHourText)"`; if both emit `"\(id.defaultDisplayName) 5 hour \(seg.fiveHourText), weekly \(seg.weeklyText)"`, joined with `"; "`.

- [ ] **Step 4: Run full test suite to verify it passes**

Run: `swift test --disable-xctest --enable-swift-testing`
Expected: PASS (32/32 tests green).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Formatting/UsageFormatters.swift Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift
git commit -m "feat: add dual 5h and weekly menu bar formatter and accessibility label"
```

---

### Task 2: Stacked 2-Line Menu Bar Renderer, `TokenUsageApp` Integration & Bundle Rebuild

**Files:**
- Modify: `Sources/TokenUsage/Views/ProviderLogos.swift`
- Create: `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift`
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift`

**Interfaces:**
- Consumes: Task 1 (`MenuBarDualSegment`, `UsageFormatters.menuBarDualSegment`, `UsageFormatters.menuBarAccessibilityLabel`), `ProviderID`, `QuotaHealth`, `SVGPathParser`, `BrandLogoSVG`.
- Produces: `ProviderLogoRenderer.drawLogo(for:in:context:)` and `MenuBarStatusRenderer.renderImage(snapshots:) -> NSImage`.

- [ ] **Step 1: Expose `ProviderLogoRenderer.drawLogo(for:in:context:)` in `Sources/TokenUsage/Views/ProviderLogos.swift`**

Cache the base 24×24 `CGPath`s once (`private static let baseGeminiPath`, `private static let baseOpenAIPath`), scale via `CGAffineTransform` into any target `rect`, use `CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()`, and extract `static func drawLogo(for providerID: ProviderID, in rect: CGRect, context: CGContext)` drawing Gemini's 4-color radial blend for `.gemini` and `NSColor.labelColor.cgColor` for `.codex`.

- [ ] **Step 2: Create `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift`**

Implement `@MainActor enum MenuBarStatusRenderer { static func renderImage(snapshots: [ProviderID: ProviderSnapshot]) -> NSImage }`:
- Constants: `barHeight = 22`, `logoSize = 13`, `prefixFont = NSFont.monospacedSystemFont(ofSize: 8, weight: .medium)`, `valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)`, `weeklyValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)`.
- For each provider in `ProviderID.allCases`: build `topLine` (`"5h "` + `seg.fiveHourText`) and `bottomLine` (`"7d "` + `seg.weeklyText`) attributed strings, measure `textWidth = ceil(max(topLine.size().width, bottomLine.size().width))`, lay out `[logo (13pt)] + [4pt gap] + [stacked 2 lines (textWidth)]`, separated by `[6pt] + [1pt vertical hairline divider, 12pt tall, tertiaryLabelColor] + [6pt]`, with `2pt` horizontal outer padding.
- Draw inside `NSImage(size: NSSize(width: totalWidth, height: barHeight), flipped: true)` (`image.isTemplate = false`), resolving `NSColor`s inside the drawing handler so dark/light menu bar appearance adapts automatically.

- [ ] **Step 3: Wire `MenuBarStatusRenderer` into `Sources/TokenUsage/App/TokenUsageApp.swift`**

Update `updateStatusBarButton(_:snapshots:)` to set:
- `button.attributedTitle = NSAttributedString()`
- `button.image = MenuBarStatusRenderer.renderImage(snapshots: snapshots)`
- `button.imagePosition = .imageOnly`
- `button.setAccessibilityLabel(UsageFormatters.menuBarAccessibilityLabel(snapshots: snapshots))`

- [ ] **Step 4: Run full test suite, build release bundle, and verify `codesign`**

Run:
```bash
swift test --disable-xctest --enable-swift-testing
./scripts/bundle.sh
codesign --verify --deep --strict build/TokenUsage.app
```
Expected: 32/32 tests pass, `build/TokenUsage.app` builds cleanly, `codesign --verify` exits 0.

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsage/Views/ProviderLogos.swift Sources/TokenUsage/Views/MenuBarStatusRenderer.swift Sources/TokenUsage/App/TokenUsageApp.swift
git commit -m "feat: render stacked 2-line 5h and weekly limits in macOS menu bar"
```
