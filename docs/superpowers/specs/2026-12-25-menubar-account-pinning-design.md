# Inline Menu Bar Pinning & Profile Labels — Short Design

**Date:** 2026-12-25
**Project:** `atos` (AI Token Usage)
**Size:** Small change
**Status:** Ready for approval

---

## Intent & Why

With multiple T3 Code Antigravity (`agy`) accounts (e.g., `alf`, `ayb`, `sascha`) alongside Codex, ATOS currently renders every working `agy` account plus Codex side by side in the macOS menu bar with no labels. That consumes too much horizontal menu bar space and makes it impossible to tell which `agy` column belongs to which account.

Letting users pin/unpin individual `agy` accounts and providers directly inline inside the popover — and displaying the pinned `agy` profile name in the menu bar — keeps the menu bar compact while keeping all accounts one click away in the popover.

## Goals, Non-Goals & Anti-Goals

- **Goals:**
  - Inline pin/unpin button directly on each `agy` account card (when multi-account) and on each single-account provider header (Codex, or single-account Gemini).
  - Persist pinned menu bar selections across app launches in `UserDefaults`.
  - Default on first run (before user customization) to **Codex + the first working `agy` account** instead of all `agy` accounts, keeping the bar compact out of the box.
  - Display the `agy` profile name inline next to the Gemini mark in the menu bar (e.g., `✦ alf 5h 98% / 7d 99%`).
  - Support pinning 0, 1, or multiple items freely, with a compact fallback menu bar icon if every item is unpinned so the popover always remains reachable.
  - Update the menu bar immediately when any pin is toggled, and keep VoiceOver accessibility labels in sync with visible columns.
- **Non-Goals:**
  - Putting menu bar toggles inside the `⋯` menu (user explicitly chose inline pins only).
  - Adding new AI providers (Claude, OpenCode) or re-enabling custom API providers.
  - Reordering providers/accounts via drag-and-drop.
- **Anti-Goals:**
  - Clicking an inline pin button accidentally toggling the provider's expand/collapse breakdown.
  - Unpinning every item making the `NSStatusItem` invisible/unclickable.
  - Newly added T3 accounts silently bloating a customized menu bar.
  - Unbounded long profile names stretching the menu bar (truncate gracefully).

## Constraints

- Native macOS 14+ AppKit (`NSStatusItem`, `MenuBarStatusRenderer`) + SwiftUI (`ProviderSectionView`), zero external dependencies, Swift 6 strict concurrency.
- Popover width remains `332pt` (with API providers off), so inline pin controls must stay compact (icon-only button with tooltip, matching existing `pin` / `pin.fill` iconography).
- Selection and column-resolution logic must live in `TokenUsageCore` so it is unit-tested via Swift Testing without AppKit.

## Approaches Considered

1. **Approach A — Explicit pinned-item model in `TokenUsageCore` *(Recommended / Chosen)*:**
   Add a `MenuBarItemID` (`.provider(ProviderID)` or `.account(provider: ProviderID, accountID: String)`) and `MenuBarPinSelection` state persisted in `UsageStore` (`UserDefaults`), plus a pure `UsageFormatters.menuBarColumns(snapshots:selection:)` resolver that outputs ordered `[MenuBarColumn]` entries with optional `profileLabel`. Before first customization, the resolver defaults to first working `agy` account + Codex; on first toggle, it materializes the effective set and persists exact user picks.
   *Why picked:* Cleanly separates first-run defaults from user customization, handles multi-pin, zero-pin fallback, and disappearing/newly added accounts without surprises, and makes all logic unit-testable in `TokenUsageCore`.
2. **Approach B — Hidden-items denylist in `UsageStore`:**
   Store hidden provider/account IDs in `UserDefaults` and filter them out in `UsageFormatters`.
   *Trade-off:* Slightly smaller state, but awkward for compact first-run defaults and causes newly added `agy` accounts to unexpectedly appear in the menu bar.
3. **Approach C — Radio picker for `agy` + boolean toggle for Codex:**
   Store `selectedGeminiAccountID: String?` plus `showCodexInMenuBar: Bool`.
   *Trade-off:* Simplest schema, but prevents pinning two `agy` accounts simultaneously and does not generalize if other providers gain multi-account support.

## Decisions Made

- **Pin placement (user decision):** Inline pin icon button directly on each `agy` account card header (`alf`, `ayb`, `sascha`) and on single-account provider headers (Codex, or single-account Gemini). Not tucked into the `⋯` menu.
  ```text
  ✦ Gemini Models                                      ⌄
  ┌────────────────────────────────────────────────────┐
  │ alf                       12K · 7d 45K        [📌] │  ← pinned (green)
  │ 5h limit                                98% left ◯ │
  │ Weekly limit                            99% left ◯ │
  └────────────────────────────────────────────────────┘
  ┌────────────────────────────────────────────────────┐
  │ ayb                        0 · 7d 12K         [📍] │  ← unpinned (muted)
  │ ...                                                │
  └────────────────────────────────────────────────────┘

  ✿ Codex (plus)                                  [📌] ⌄
  ```
- **Menu bar profile label (user decision):** Show the pinned `agy` account's `displayName` inline between the Gemini logo and the stacked `5h` / `7d` column (vertically centered, truncated cleanly if long):
  ```text
  1 agy + Codex:   ✦ alf 5h 98% | ✿ 5h --
                         7d 99% |   7d 26%

  2 agy + Codex:   ✦ alf 5h 98% | ayb 5h 100% | ✿ 5h --
                         7d 99% |     7d 100% |   7d 26%

  None pinned:     [compact fallback icon]
  ```
- **First-run default & multi-pin (proposed call):** Before the user clicks any pin, default to Codex + the first working `agy` account (falling back to the first discovered `agy` account if none have windows yet). Any number of items (0, 1, or many) may be pinned independently.
- **Click isolation (proposed call):** Place the provider header's inline pin button outside the expand/collapse `Button` in `ProviderSectionView` so pinning never toggles the breakdown disclosure.

## Left to the Builder

- Exact typography, padding, and truncation limit (e.g., max ~10 chars with `…` or pixel width cap) for `profileLabel` in `MenuBarStatusRenderer`.
- Fallback icon drawing when zero items are pinned (e.g., compact monochrome ATOS gauge/symbol at `22pt` bar height) and matching accessibility label.
- Handling stale/errored pinned accounts (keep pinned item visible with `--` placeholders rather than silently vanishing).
- Unit tests in `TokenUsageCoreTests` covering default resolution (1 account, 3 accounts, errored first account), toggling/persistence, multi-pin, zero-pin empty columns, disappearing account IDs, profile label formatting, and accessibility labels.
