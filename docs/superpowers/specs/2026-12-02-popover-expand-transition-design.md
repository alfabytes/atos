# Smooth Popover Expand/Collapse Transition — Short Design

**Date:** 2026-12-02
**Project:** `atos` (AI Token Usage)
**Size:** Small change
**Status:** Ready for approval

---

## Intent & Why

When expanding or collapsing a provider's model/profile breakdown inside ATOS's menu bar popover, three visual bugs occur today:
1. `NSPopover` fails to grow reliably when a section expands, clipping the lower provider and the `Auto-refresh / Quit` footer.
2. Collapsing uses SwiftUI's default opacity removal without clipping, leaving the fading table visibly overlapping behind the footer.
3. The disclosure chevron swaps between `chevron.down` and `chevron.up` instead of rotating smoothly.

Making expand/collapse feel crisp and native keeps the popover compact at rest while letting users inspect model/profile usage without layout glitches.

## Goals, Non-Goals & Anti-Goals

- **Goals:**
  - Smoothly animate the `NSPopover` height in lockstep with inline section expand/collapse (and `Show 7-Day Charts` toggles).
  - Strictly clip/mask expanding and collapsing breakdown cards so content never bleeds over sibling sections or the footer.
  - Smoothly rotate a single `chevron.down` icon (`0°` ↔ `180°`).
  - Keep both providers independently expandable, capping popover height with vertical scrolling if content ever exceeds a sensible max height (e.g., `560pt`).
- **Non-Goals:**
  - Changing the popover's visual theme, typography, or breakdown table columns.
  - Replacing `NSPopover` with a custom `NSPanel` or SwiftUI `MenuBarExtra`.
  - Adding single-open accordion auto-collapse (multi-expand remains preserved).
- **Anti-Goals:**
  - Clipping the footer or lower provider when expanded.
  - Visible ghost/overlap text bleeding over the footer during collapse.
  - Jarring initial-open resize animation when clicking the menu bar icon.

## Constraints

- Native macOS 14+ AppKit (`NSPopover` + `NSHostingController`) + SwiftUI, zero external dependencies, Swift 6 strict concurrency.
- Must work cleanly both when `showCharts` is off (compact pill) and on (7-day sparkline charts), and with any number of models/profiles.

## Approaches Considered

1. **Approach A — Synced `NSPopover` `contentSize` animation + clipped height-reveal container *(Picked)*:**
   Measure fitted content height in SwiftUI via a `PreferenceKey` (capped at `560pt` with scroll fallback), report it to `AppDelegate`, disable `hostingController.sizingOptions = [.preferredContentSize]`, and animate `popover.contentSize` inside `NSAnimationContext` (`~0.22s`, ease-in-out; instant on initial open). Pair with a `.clipped()` height/opacity reveal wrapper around `ExpandedBreakdownView` and a rotating `chevron.down`.
   *Why picked:* Fixes both root causes (popover height clipping and collapse overlap bleed) while keeping the native macOS popover arrow, vibrancy, and dismissal behavior with minimal AppKit glue.
2. **Approach B — Fix `NSPopover` `preferredContentSize` only + clipped SwiftUI reveal:**
   Smallest diff, but `NSPopover` snaps its height on frame 0 while SwiftUI animates inside it, creating a brief empty gap on expand or clipping the tail of collapse.
3. **Approach C — Custom floating `NSPanel` with `NSVisualEffectView`:**
   Full control over window frame animation, but drops the native popover caret and adds manual click-outside dismissal, screen-edge clamping, and Escape handling.

## Decisions Made

- **Interaction model:** Smooth inline expand/collapse (Approach A).
- **Multi-expand:** Both Gemini and Codex stay independently expandable (`UsageStore.expandedProviders`), with a max-height scroll cap (`560pt`) so tall breakdowns never clip off-screen. *(Proposed default; easy to switch to single-open accordion if desired.)*
- **Animation synchronization:** Use matching `0.22s` ease-in-out timing for `NSAnimationContext` (`popover.contentSize`), the clipped breakdown height/opacity reveal, and the `180°` chevron rotation. Apply initial popover size synchronously before/on show so opening the popover never visibly bounces.

## Left to the Builder

- Extract pure popover height clamping logic into `TokenUsageCore` (or testable helper) with unit tests covering collapsed, expanded, and max-height capped states.
- Fine-tune the clipped height-reveal modifier (`ExpandedBreakdownView` intrinsic height measurement + `.frame(height: isExpanded ? measuredHeight : 0, alignment: .top).clipped()`) so both expand and collapse stay locked to the top edge with zero overlap.
- Verify live in `build/ATOS.app` across Gemini expand/collapse, Codex expand/collapse, both expanded simultaneously, and `Show 7-Day Charts` toggled.
