# Defer Width-Changing Menu Bar Updates & Drop Profile Name Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prevent `NSPopover` from jumping sideways when pinning/unpinning items by deferring width-changing status bar updates until `popoverDidClose`, and remove `agy` profile name text from `MenuBarStatusRenderer` so the menu bar renders icon + stacked `5h`/`7d` only.

**Architecture:** Add a pure `PopoverLayoutMetrics.shouldDeferStatusBarUpdate(isPopoverShown:currentImageWidth:nextImageWidth:)` predicate in `TokenUsageCore` with unit tests. Wire it into `AppDelegate` in `TokenUsageApp.swift` so width-changing status bar renders while `popover.isShown` set a pending flag and flush cleanly in `popoverDidClose`, while same-width refreshes apply live. Strip `profileLabel` measurement/drawing from `MenuBarStatusRenderer.swift` while preserving `MenuBarDualSegment.profileLabel` for VoiceOver accessibility labels.

**Tech Stack:** Swift 6.0, AppKit (`NSStatusItem`, `NSPopoverDelegate`, `NSImage`, `CoreGraphics`), Swift Testing (`import Testing`).

**Spec:** [docs/superpowers/specs/2026-12-25-menubar-no-jump-compact-design.md](file:///Users/tentanganakbahagia/Documents/Mine/atos/docs/superpowers/specs/2026-12-25-menubar-no-jump-compact-design.md)

## Global Constraints

- Native macOS 14.0+ AppKit + SwiftUI, Swift 6 strict concurrency (`Sendable`, `@MainActor`), zero external dependencies.
- Keep `PopoverLayoutMetrics.defaultMaxHeight` (`560pt`) and expand/collapse behavior unchanged.
- Preserve `profileLabel` in `MenuBarDualSegment` and `UsageFormatters.menuBarAccessibilityLabel` for VoiceOver.
- Pure deferral logic lives in `TokenUsageCore` and is verified by Swift Testing unit tests.

## Review Focus

- **Initial status bar render (`currentImageWidth == nil`):** Must never be deferred even if `isPopoverShown` is true.
- **Same-width live refresh while popover is open (`delta <= 0.5pt`):** Must apply immediately so live percentage updates still show without shifting the popover.
- **Toggle ON then back OFF while popover is open:** Returning to the original image width applies immediately and clears `hasPendingStatusBarUpdate`.
- **Non-finite widths (`NaN`, `.infinity`):** Must safely return `false` rather than silently deferring forever.
- **Zero-pin fallback transition on close:** Unpinning all items while open must defer while shown and flush cleanly to the `22x22` fallback icon and `"ATOS — no providers pinned"` accessibility label in `popoverDidClose`.

---

## File Structure

- **Modify:** `Sources/TokenUsageCore/Support/PopoverLayoutMetrics.swift` — add `shouldDeferStatusBarUpdate(isPopoverShown:currentImageWidth:nextImageWidth:)`.
- **Modify:** `Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift` — add Swift Testing coverage for status bar deferral gating.
- **Modify:** `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift` — remove `profileLabel` font, gap, width measurement, and drawing.
- **Modify:** `Sources/TokenUsage/App/TokenUsageApp.swift` — defer width-changing status bar updates while `popover.isShown` and flush pending updates inside `popoverDidClose`.

---

### Task 1: `PopoverLayoutMetrics.shouldDeferStatusBarUpdate` Pure Gating Helper

**Files:**
- Modify: `Sources/TokenUsageCore/Support/PopoverLayoutMetrics.swift`
- Test: `Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift`

**Interfaces:**
- Consumes: `PopoverLayoutMetrics.heightChangeTolerance` (`0.5`).
- Produces:
  - `PopoverLayoutMetrics.shouldDeferStatusBarUpdate(isPopoverShown: Bool, currentImageWidth: Double?, nextImageWidth: Double) -> Bool`

- [ ] **Step 1: Write failing unit test in `Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift`**

Append to `Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift`:
```swift
@Test func popoverLayoutMetricsDefersOnlyWidthChangingStatusBarUpdatesWhileShown() {
    // Closed popover never defers
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: false,
            currentImageWidth: 60,
            nextImageWidth: 120
        ) == false
    )

    // Initial nil image width never defers
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: nil,
            nextImageWidth: 120
        ) == false
    )

    // Same-width (or <= 0.5pt) update while shown applies live
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: 120,
            nextImageWidth: 120.4
        ) == false
    )

    // Real width change while shown defers until popover closes
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: 60,
            nextImageWidth: 120
        ) == true
    )
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: 120,
            nextImageWidth: 22
        ) == true
    )

    // Non-finite widths never defer
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: .nan,
            nextImageWidth: 120
        ) == false
    )
    #expect(
        PopoverLayoutMetrics.shouldDeferStatusBarUpdate(
            isPopoverShown: true,
            currentImageWidth: 60,
            nextImageWidth: .infinity
        ) == false
    )
}
```

- [ ] **Step 2: Run test to verify failure**

Run: `swift test --disable-xctest --enable-swift-testing --filter popoverLayoutMetricsDefersOnlyWidthChangingStatusBarUpdatesWhileShown`
Expected: FAIL with compiler error (`type 'PopoverLayoutMetrics' has no member 'shouldDeferStatusBarUpdate'`).

- [ ] **Step 3: Implement `shouldDeferStatusBarUpdate` in `Sources/TokenUsageCore/Support/PopoverLayoutMetrics.swift`**

Add:
```swift
public static func shouldDeferStatusBarUpdate(
    isPopoverShown: Bool,
    currentImageWidth: Double?,
    nextImageWidth: Double
) -> Bool
```
Return `false` unless `isPopoverShown == true`, `let currentImageWidth`, `currentImageWidth.isFinite`, `nextImageWidth.isFinite`, and `abs(nextImageWidth - currentImageWidth) > heightChangeTolerance`.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --disable-xctest --enable-swift-testing`
Expected: PASS (62 tests passing).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Support/PopoverLayoutMetrics.swift Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift
git commit -m "feat(core): add width-change status bar update deferral helper"
```

---

### Task 2: Defer Width-Changing Status Bar Updates & Remove Profile Name From Menu Bar

**Files:**
- Modify: `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift`
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift`

**Interfaces:**
- Consumes: `PopoverLayoutMetrics.shouldDeferStatusBarUpdate(isPopoverShown:currentImageWidth:nextImageWidth:)` from Task 1.
- Produces: Stationary `NSPopover` during pin/unpin with deferred status bar flush in `popoverDidClose`, and icon-only `MenuBarStatusRenderer` output (`✦ 5h 99% / 7d 99%`).

- [ ] **Step 1: Remove profile label drawing from `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift`**

- Remove `profileLabelGap`, `profileLabelFont`, `profileLabelColor`, and `MeasuredDualSegment.labelWidth` / `labelHeight`.
- Measure and draw only the stacked `5h` / `7d` lines per segment (`totalWidth == valuesWidth`), keeping `totalWidth` math aligned with cursor advances.

- [ ] **Step 2: Defer width-changing status bar updates in `Sources/TokenUsage/App/TokenUsageApp.swift`**

- Add `private var hasPendingStatusBarUpdate = false` to `AppDelegate`.
- In `updateStatusBarButton(_:snapshots:selection:apiSegments:)`:
  - Render `nextImage = MenuBarStatusRenderer.renderImage(snapshots: snapshots, selection: selection, apiSegments: apiSegments)`.
  - Check `PopoverLayoutMetrics.shouldDeferStatusBarUpdate(isPopoverShown: popover?.isShown ?? false, currentImageWidth: button.image.map { Double($0.size.width) }, nextImageWidth: Double(nextImage.size.width))`.
  - If `true`: set `hasPendingStatusBarUpdate = true` and return without mutating `button.image` or accessibility label.
  - If `false`: set `hasPendingStatusBarUpdate = false`, assign `button.attributedTitle = NSAttributedString()`, `button.image = nextImage`, `button.imagePosition = .imageOnly`, and update `button.setAccessibilityLabel(...)`.
- In `popoverDidClose(_:)`:
  - After setting `lastPopoverClosedAt = Date()`, if `hasPendingStatusBarUpdate`, clear `hasPendingStatusBarUpdate = false` and immediately call `updateStatusBarTitle(snapshots: store.snapshots, selection: store.menuBarSelection, apiSegments: store.pinnedAPISegments)`.

- [ ] **Step 3: Run full test suite, build release bundle, and verify signature**

Run: `swift test --disable-xctest --enable-swift-testing && ./scripts/bundle.sh && codesign --verify --deep --strict build/ATOS.app`
Expected: All 62 unit tests pass, `build/ATOS.app` builds cleanly, and `codesign --verify` exits 0.

- [ ] **Step 4: Commit**

```bash
git add Sources/TokenUsage/Views/MenuBarStatusRenderer.swift Sources/TokenUsage/App/TokenUsageApp.swift
git commit -m "fix(ui): defer width-changing menu bar updates while popover is open and hide profile label"
```
