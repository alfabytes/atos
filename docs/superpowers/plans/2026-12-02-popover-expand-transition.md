# Smooth Popover Expand/Collapse Transition Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make expanding and collapsing provider detail breakdowns inside ATOS's menu bar popover smoothly resize `NSPopover` in lockstep with a strictly clipped SwiftUI reveal and rotating chevron, with zero bottom clipping or footer overlap bleed.

**Architecture:** Extract pure popover height clamping and resize-animation gating into `PopoverLayoutMetrics` in `TokenUsageCore`. In `TokenUsage`, wrap `ExpandedBreakdownView` in a top-aligned, clipped `CollapsibleDisclosure` view with a `180°` rotating chevron, measure total popover height in `PopoverRootView` via a `PreferenceKey` (with top-pinned alignment and `560pt` scroll cap), and drive `NSPopover.contentSize` from `AppDelegate` using synchronized `0.22s` ease-in-out `NSAnimationContext` updates.

**Tech Stack:** Swift 6.0, SwiftUI, AppKit (`NSPopover`, `NSHostingController`, `NSAnimationContext`, `QuartzCore`), Swift Testing (`import Testing`).

**Spec:** [docs/superpowers/specs/2026-12-02-popover-expand-transition-design.md](file:///Users/tentanganakbahagia/.t3/projects/token-usage/docs/superpowers/specs/2026-12-02-popover-expand-transition-design.md)

## Global Constraints

- macOS 14.0+ native AppKit + SwiftUI, Swift 6 strict concurrency (`Sendable`, `@MainActor`), zero external dependencies.
- Keep both providers independently expandable (`UsageStore.expandedProviders`); do not alter breakdown table columns, visual theme, or `NSPopover` arrow chrome.
- Animation duration `0.22s` ease-in-out shared across `NSAnimationContext`, `CollapsibleDisclosure`, and chevron rotation; initial open applies popover size synchronously with no bounce.
- Max popover height cap `560pt` with vertical scrolling enabled only when content exceeds the cap.

## Review Focus

- Non-finite (`NaN`, `.infinity`) or zero/negative SwiftUI geometry measurements must clamp safely to `[120, 560]` instead of passing invalid heights to `NSPopover.contentSize`.
- Sub-pixel SwiftUI layout jitter (`<= 0.5pt` delta) during 1-second countdown ticks must not re-trigger `NSPopover` resize animations.
- Rapid double-toggling expand/collapse or toggling `Show 7-Day Charts` while expanded must never leave `NSPopover` stuck at a stale height or leave the header jittering off the top edge.
- Collapsed `CollapsibleDisclosure` must disable hit-testing and hide from accessibility while taking `0pt` vertical space (including top spacing) so collapsed layout matches today's compact card spacing.
- Initial popover launch (before any user click) must compute and set the exact collapsed height prior to `popover.show(...)` so opening never visibly resizes.

---

## File Structure

- **Create:** `Sources/TokenUsageCore/Support/PopoverLayoutMetrics.swift` — pure height clamping (`[120, 560]`), scroll threshold, and resize-animation gating (`shouldAnimateResize`).
- **Create:** `Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift` — Swift Testing unit tests covering normal, capped, invalid/non-finite measurements, initial-open snap, and jitter suppression.
- **Modify:** `Sources/TokenUsage/Views/ProviderSectionView.swift` — add `CollapsibleDisclosure` top-aligned clipped height/opacity reveal container and rotate a single `chevron.down` by `180°` on `0.22s` ease-in-out.
- **Modify:** `Sources/TokenUsage/Views/PopoverRootView.swift` — measure content height via `PreferenceKey`, clamp with `PopoverLayoutMetrics`, pin content `.top` inside a conditional-scroll container, and emit `onContentSizeChange: ((CGSize) -> Void)?`.
- **Modify:** `Sources/TokenUsage/App/TokenUsageApp.swift` — remove `hostingController.sizingOptions = [.preferredContentSize]`, initialize `popover.contentSize` before first show, and synchronize live height changes via `NSAnimationContext` (`0.22s`, `.easeInEaseOut`).

---

### Task 1: `PopoverLayoutMetrics` Pure Height Clamping & Resize Gating

**Files:**
- Create: `Sources/TokenUsageCore/Support/PopoverLayoutMetrics.swift`
- Test: `Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift`

**Interfaces:**
- Consumes: `Foundation` only.
- Produces:
  - `PopoverLayoutMetrics.defaultMinHeight: Double` (`120`)
  - `PopoverLayoutMetrics.defaultMaxHeight: Double` (`560`)
  - `PopoverLayoutMetrics.heightChangeTolerance: Double` (`0.5`)
  - `PopoverLayoutMetrics.resolve(measuredHeight: Double, minHeight: Double = defaultMinHeight, maxHeight: Double = defaultMaxHeight) -> PopoverLayoutMetrics` (fields: `contentHeight: Double`, `popoverHeight: Double`, `needsScroll: Bool`)
  - `PopoverLayoutMetrics.shouldAnimateResize(currentHeight: Double?, targetHeight: Double, isPopoverShown: Bool) -> Bool`
  - `PopoverLayoutMetrics.shouldApplyResize(currentHeight: Double?, targetHeight: Double) -> Bool`

- [ ] **Step 1: Write failing unit tests in `Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift`**

```swift
import Testing
@testable import TokenUsageCore

@Test func popoverLayoutMetricsPassesThroughNormalHeightWithoutScroll() {
    let metrics = PopoverLayoutMetrics.resolve(measuredHeight: 331.4)
    #expect(metrics.contentHeight == 332)
    #expect(metrics.popoverHeight == 332)
    #expect(metrics.needsScroll == false)
}

@Test func popoverLayoutMetricsCapsTallContentAndEnablesScroll() {
    let metrics = PopoverLayoutMetrics.resolve(measuredHeight: 642.2)
    #expect(metrics.contentHeight == 643)
    #expect(metrics.popoverHeight == 560)
    #expect(metrics.needsScroll == true)
}

@Test func popoverLayoutMetricsSanitizesNonFiniteAndTinyHeights() {
    for invalid in [Double.nan, -50, 0, 40] {
        let metrics = PopoverLayoutMetrics.resolve(measuredHeight: invalid)
        #expect(metrics.popoverHeight == PopoverLayoutMetrics.defaultMinHeight)
        #expect(metrics.needsScroll == false)
    }

    let infinite = PopoverLayoutMetrics.resolve(measuredHeight: .infinity)
    #expect(infinite.popoverHeight == PopoverLayoutMetrics.defaultMaxHeight)
    #expect(infinite.needsScroll == true)
}

@Test func popoverLayoutMetricsGatesResizeAndAnimationCleanly() {
    // Initial open or hidden popover: apply without animation
    #expect(PopoverLayoutMetrics.shouldApplyResize(currentHeight: nil, targetHeight: 340) == true)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: nil, targetHeight: 340, isPopoverShown: true) == false)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: 340, targetHeight: 460, isPopoverShown: false) == false)

    // Sub-pixel jitter within tolerance: skip apply and animation
    #expect(PopoverLayoutMetrics.shouldApplyResize(currentHeight: 340, targetHeight: 340.4) == false)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: 340, targetHeight: 340.4, isPopoverShown: true) == false)

    // Real height change while shown: apply and animate
    #expect(PopoverLayoutMetrics.shouldApplyResize(currentHeight: 340, targetHeight: 460) == true)
    #expect(PopoverLayoutMetrics.shouldAnimateResize(currentHeight: 340, targetHeight: 460, isPopoverShown: true) == true)
}
```

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --disable-xctest --enable-swift-testing --filter popoverLayoutMetrics`
Expected: FAIL with compiler error (`cannot find 'PopoverLayoutMetrics' in scope`).

- [ ] **Step 3: Implement `PopoverLayoutMetrics` in `Sources/TokenUsageCore/Support/PopoverLayoutMetrics.swift`**

Implement `public struct PopoverLayoutMetrics: Sendable, Equatable` matching the exact interface above:
- `resolve`: if `measuredHeight == .infinity`, set `contentHeight = maxHeight`, `popoverHeight = maxHeight`, `needsScroll = true`; if `!measuredHeight.isFinite || measuredHeight <= 0`, clamp to `minHeight` with `needsScroll = false`; otherwise `ceiled = ceil(measuredHeight)`, `contentHeight = max(minHeight, ceiled)`, `popoverHeight = min(maxHeight, contentHeight)`, `needsScroll = contentHeight > maxHeight`.
- `shouldApplyResize`: returns `true` when `currentHeight == nil` or `abs(targetHeight - currentHeight!) > heightChangeTolerance`.
- `shouldAnimateResize`: returns `isPopoverShown && currentHeight != nil && shouldApplyResize(currentHeight: currentHeight, targetHeight: targetHeight)`.

- [ ] **Step 4: Run unit tests to verify pass**

Run: `swift test --disable-xctest --enable-swift-testing`
Expected: PASS (all existing 41 tests + 4 new `popoverLayoutMetrics` tests = 45 tests passing).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Support/PopoverLayoutMetrics.swift Tests/TokenUsageCoreTests/PopoverLayoutMetricsTests.swift
git commit -m "feat(core): add PopoverLayoutMetrics for clamped height and resize gating"
```

---

### Task 2: Clipped Disclosure Reveal, Rotating Chevron & Synced `NSPopover` Height Animation

**Files:**
- Modify: `Sources/TokenUsage/Views/ProviderSectionView.swift:17-102`
- Modify: `Sources/TokenUsage/Views/PopoverRootView.swift:37-60, 190-240`
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift:41-55, 102-116, 171-193`

**Interfaces:**
- Consumes: `PopoverLayoutMetrics` from Task 1.
- Produces:
  - `PopoverRootView.init(store:launchAtLogin:onContentSizeChange:onQuit:)` with default `onContentSizeChange: ((CGSize) -> Void)? = nil`
  - `CollapsibleDisclosure` (private helper inside `ProviderSectionView.swift`)

- [ ] **Step 1: Update `ProviderSectionView.swift` with `CollapsibleDisclosure` and rotating chevron**

In `Sources/TokenUsage/Views/ProviderSectionView.swift`:
- Define a constant `private static let disclosureAnimation = Animation.easeInOut(duration: 0.22)` (matching `NSAnimationContext`).
- Change the toggle button's `withAnimation` to `withAnimation(Self.disclosureAnimation)`.
- Replace `Image(systemName: isExpanded ? "chevron.up" : "chevron.down")` with a single `Image(systemName: "chevron.down")` + `.rotationEffect(.degrees(isExpanded ? 180 : 0))` + `.animation(Self.disclosureAnimation, value: isExpanded)`.
- Replace the raw `if isExpanded, let tokens = snapshot?.tokens { ExpandedBreakdownView(tokens: tokens) }` with a private `CollapsibleDisclosure(isExpanded: isExpanded, topSpacing: 9)` wrapper rendered whenever `let tokens = snapshot?.tokens`:
  - Inside `CollapsibleDisclosure`, measure the intrinsic height of `content().padding(.top, topSpacing)` via a background `GeometryReader` + `PreferenceKey` while keeping `.fixedSize(horizontal: false, vertical: true)` so the height is already known even while collapsed.
  - Constrain the outer frame to `.frame(height: isExpanded ? (measuredHeight > 0 ? measuredHeight : nil) : 0, alignment: .top)`, apply `.opacity(isExpanded ? 1 : 0)`, `.offset(y: isExpanded ? 0 : -4)`, `.clipped()`, `.allowsHitTesting(isExpanded)`, `.accessibilityHidden(!isExpanded)`, and `.animation(.easeInOut(duration: 0.22), value: isExpanded)`.
  - Place `CollapsibleDisclosure` inside a `spacing: 0` container below the card body (so collapsed state adds `0pt` vertical height instead of an extra `9pt` stack gap).

- [ ] **Step 2: Update `PopoverRootView.swift` to measure, clamp, top-pin, and report size**

In `Sources/TokenUsage/Views/PopoverRootView.swift`:
- Add `let onContentSizeChange: ((CGSize) -> Void)?` (defaulting to `nil` via an explicit `init` or stored property with default).
- Track `@State private var measuredContentHeight: Double = 0`.
- Compute `popoverWidth: CGFloat = store.isAPIProvidersEnabled ? 340 : 332` and `metrics = PopoverLayoutMetrics.resolve(measuredHeight: measuredContentHeight)`.
- Measure the inner padded `VStack` height via a private `PopoverContentHeightKey: PreferenceKey` + `.background(GeometryReader { proxy in Color.clear.preference(key: PopoverContentHeightKey.self, value: proxy.size.height) })`.
- Wrap the inner `VStack` in `ScrollView(.vertical, showsIndicators: metrics.needsScroll)` with `.scrollDisabled(!metrics.needsScroll)` and `.frame(width: popoverWidth, maxHeight: .infinity, alignment: .top)` so the header stays pinned at the top edge while the popover resizes.
- On `.onPreferenceChange(PopoverContentHeightKey.self)`, update `measuredContentHeight = newHeight` and invoke `onContentSizeChange?(CGSize(width: popoverWidth, height: resolved.popoverHeight))`.

- [ ] **Step 3: Sync `NSPopover.contentSize` in `TokenUsageApp.swift`**

In `Sources/TokenUsage/App/TokenUsageApp.swift`:
- Add `import QuartzCore` (for `CAMediaTimingFunction`) and `private var currentPopoverHeight: Double?`.
- Remove `hostingController.sizingOptions = [.preferredContentSize]`.
- Wire `PopoverRootView`'s `onContentSizeChange`:
  - Check `PopoverLayoutMetrics.shouldApplyResize(currentHeight: currentPopoverHeight, targetHeight: Double(size.height))`; return early if `false`.
  - Check `PopoverLayoutMetrics.shouldAnimateResize(currentHeight: currentPopoverHeight, targetHeight: Double(size.height), isPopoverShown: popover.isShown)`.
  - If `true`, update `popover.contentSize = size` inside `NSAnimationContext.runAnimationGroup` with `context.duration = 0.22`, `context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)`, `context.allowsImplicitAnimation = true`.
  - If `false`, set `popover.contentSize = size` directly without animation.
  - Store `currentPopoverHeight = Double(size.height)`.
- In `togglePopover(_:)`, right before `popover.show(...)`, if `currentPopoverHeight == nil`, call `popover.contentViewController?.view.layoutSubtreeIfNeeded()`, resolve the fitting height through `PopoverLayoutMetrics.resolve(measuredHeight:)`, set `popover.contentSize` synchronously, and record `currentPopoverHeight`.

- [ ] **Step 4: Build, test, and package `build/ATOS.app`**

Run:
```bash
swift test --disable-xctest --enable-swift-testing
./scripts/bundle.sh
codesign --verify --deep --strict build/ATOS.app
```
Expected: All 45 Swift Testing tests pass, release build compiles cleanly with Swift 6 strict concurrency, and `build/ATOS.app` passes strict codesign verification.

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsage/Views/ProviderSectionView.swift Sources/TokenUsage/Views/PopoverRootView.swift Sources/TokenUsage/App/TokenUsageApp.swift
git commit -m "feat(ui): animate popover height and clipped reveal smoothly on expand/collapse"
```
