# Defer Width-Changing Menu Bar Updates & Drop Profile Name — Short Design

**Date:** 2026-12-25
**Project:** `atos` (AI Token Usage)
**Size:** Small change
**Status:** Ready for approval

---

## Intent & Why

Two polish issues showed up in live use after adding inline menu bar pinning:
1. Toggling a pin while the popover is open immediately resizes the `variableLength` `NSStatusItem` button, which causes macOS's `NSPopover` to jump horizontally and point off-center relative to the status bar pill.
2. Showing the `agy` profile name (`alf`) inline in the menu bar adds extra visual clutter and width that isn't needed when users already know which account they pinned.

## Goals, Non-Goals & Anti-Goals

- **Goals:**
  - Keep `NSPopover` completely stationary while the user clicks pin/unpin buttons inside the popover.
  - Apply any deferred width-changing menu bar update immediately when `popoverDidClose` fires.
  - Continue applying same-width menu bar updates (e.g., percentage refreshes that don't change button width) live while the popover is open.
  - Stop rendering `profileLabel` text inside `MenuBarStatusRenderer` so pinned `agy` accounts render compactly (`✦ 5h 99% / 7d 99% | ✿ 5h -- / 7d 26%`).
  - Preserve `profileLabel` in `UsageFormatters.menuBarAccessibilityLabel` so VoiceOver still identifies which `agy` account is shown.
- **Non-Goals:**
  - Changing the popover max height cap (`560pt`) or expand/collapse animation behavior.
  - Replacing `NSPopover` with a custom `NSPanel`.
  - Removing inline pin buttons or changing `MenuBarPinSelection` persistence rules.
- **Anti-Goals:**
  - `NSPopover` shifting horizontally or pointing at neighboring menu bar icons when pinning/unpinning.
  - Stale menu bar state lingering after the popover closes.

## Constraints

- Native macOS 14+ AppKit (`NSStatusItem`, `NSPopoverDelegate`) + SwiftUI, Swift 6 strict concurrency, zero external dependencies.
- Pure width-deferral decision logic lives in `TokenUsageCore` with unit tests.

## Approaches Considered

1. **Approach A — Defer width-changing menu bar updates until `popoverDidClose` *(Chosen)*:**
   While `popover.isShown` is true, check whether the newly rendered status bar image changes width beyond a `0.5pt` tolerance. If it does, mark a pending update and leave `button.image` untouched until `popoverDidClose`, then immediately flush from live `UsageStore` state. Same-width updates apply immediately and clear any pending flag.
   *Why picked:* Guarantees zero horizontal popover jump and zero AppKit redraw flicker across macOS versions, keeps the popover arrow centered, and requires minimal, testable glue.
2. **Approach B — Live menu bar update anchored to the status item's trailing edge:**
   Updates the bar live while pinning, but shifts the popover caret off-center to the right edge and risks 1-frame AppKit window-layout twitches on width changes.
3. **Approach C — Custom floating `NSPanel`:**
   Full frame control, but drops the native popover arrow and adds custom dismissal and screen-edge logic disproportionate to the fix.

## Decisions Made

- **Jump prevention (user decision — Approach A):** Defer width-changing status bar updates while the popover is open; flush immediately in `popoverDidClose`.
- **Menu bar profile name (user decision):** Remove `profileLabel` drawing from `MenuBarStatusRenderer` so the bar renders icon + stacked `5h`/`7d` only (`✦ 5h 99% / 7d 99% | ✿ 5h -- / 7d 26%`).
- **VoiceOver retention (proposed call):** Keep `profileLabel` in `MenuBarDualSegment` and `UsageFormatters.menuBarAccessibilityLabel` so screen readers still announce which `agy` profile is pinned.

## Left to the Builder

- Add a pure `shouldDeferStatusBarUpdate(isPopoverShown:currentImageWidth:nextImageWidth:)` helper in `TokenUsageCore` with unit tests covering closed popover, nil initial width, same-width live refresh, and width-changing open popover.
- Remove `profileLabel` measurement/drawing from `MenuBarStatusRenderer` and ensure `totalWidth` matches drawn width cleanly.
- Rebuild `build/ATOS.app` and verify all unit tests and `codesign --verify` pass.
