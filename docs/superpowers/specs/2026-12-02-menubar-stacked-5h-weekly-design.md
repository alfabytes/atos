# Stacked 2-Line Menu Bar (5h + Weekly) — Short Design

**Date:** 2026-12-02
**Project:** `/Users/tentanganakbahagia/.t3/projects/token-usage`
**Status:** Ready for approval

---

## Intent & Why
Show **both** the **5-hour** and **Weekly (7d)** remaining percentages for each provider right in the macOS menu bar—in a compact, Scaler-style stacked 2-line layout (**Option A**)—so the user sees both rolling windows at a glance without crowding the MacBook notch.

## Goals, Non-Goals & Anti-Goals
- **Goals:**
  - Compact stacked 2-line layout per provider inside the 22pt macOS menu bar height:
    - `[Gemini 4-color logo]` + `5h 71%` (top) / `7d 69%` (bottom) `|` `[OpenAI blossom]` + `5h 100%` (top) / `7d 90%` (bottom).
  - Each line (`5h` and `7d`) independently tints by its own `QuotaHealth` (`> 50%` normal label color, `21–50%` amber, `≤ 20%` red, unavailable muted `--`).
  - When a provider has no 5h limit (e.g. Starter tier) or is unavailable, render `5h --` over `7d 32%` (or `--` on both) so vertical alignment never jumps.
  - Keep VoiceOver accessibility label updated with both values (e.g. `"Gemini 5 hour 71%, weekly 69%; Codex 5 hour 100%, weekly 90%"`).
- **Non-Goals:** Changing popover UI, data collectors, refresh intervals, or adding a menu bar style switcher in v1.
- **Anti-Goals:** Swallowing clicks or breaking `.transient` popover toggle, blurry text on Retina displays, or broken colors on light vs. dark menu bar wallpapers.

## Approaches Considered
1. **Dynamic Vector `NSImage(size:flipped:true)` on `statusItem.button.image` (Picked):** Render both logos, stacked 9pt monospaced-digit labels, and divider inside an `NSImage` drawing handler (`isTemplate = false`, resolving dynamic `NSColor.labelColor` / `secondaryLabelColor` / `.systemOrange` / `.systemRed` per draw pass). Preserves native `NSStatusBarButton` click handling, popover anchoring, Retina crispness, and automatic light/dark menu bar wallpaper adaptation.
2. **Embedded SwiftUI `NSHostingView` inside `statusItem.button`:** Simpler `HStack`/`VStack` syntax, but fragile on macOS (requires manual `statusItem.length` sync, custom `hitTest` pass-through so clicks still toggle the popover, and loses native status-bar click highlight).

## Design Details & What's Left to the Builder
- Add a pure formatter model `MenuBarDualSegment` + `UsageFormatters.menuBarDualSegment(snapshot:)` in `TokenUsageCore` returning `(fiveHourText, fiveHourHealth, weeklyText, weeklyHealth)` plus an accessibility description helper—fully unit-tested.
- Implement `MenuBarStatusRenderer.renderImage(snapshots:)` in `Sources/TokenUsage/Views/MenuBarStatusRenderer.swift` computing exact dynamic width from measured text + 13pt official logos + thin vertical divider (`|`), using tabular 9pt monospaced digits (`5h` top, `7d` bottom with subtle dimmed prefix labels `5h` / `7d` and slightly softer alpha on healthy `7d` values).
- Update `TokenUsageApp.swift` to assign `button.image = ...` (clearing `button.attributedTitle`) and `button.setAccessibilityLabel(...)`.
- Rebuild & ad-hoc sign `build/TokenUsage.app`.
