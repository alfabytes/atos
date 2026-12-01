# Provider Logos & Unified Header Controls — Short Design

**Date:** 2026-12-02
**Project:** `/Users/tentanganakbahagia/.t3/projects/token-usage`
**Status:** Ready for approval

---

## Intent & Why
Fix two visual rough edges spotted in the live `TokenUsage.app` screenshot:
1. The popover header's Refresh (`↻`) and Menu (`⋯`) controls looked mismatched in shape/height (due to `.buttonStyle(.bordered)` vs `.menuStyle(.borderedButton)`) and macOS auto-focused `⋯` with a distracting blue focus ring.
2. Replace generic `G` / `C` letters in the menu bar and plain colored dots in the popover headers with recognizable **Gemini (4-point sparkle)** and **OpenAI/Codex (6-petal knot)** vector logos.

## Goals, Non-Goals & Anti-Goals
- **Goals:** Identical 26×26 dark rounded-square icon buttons for `↻` and `⋯` with hover highlight and no initial focus ring; crisp vector Gemini & OpenAI logos in **both** the macOS menu bar strip and popover provider headers.
- **Non-Goals:** Adding new providers, changing polling/data logic, or adding bundled image assets.
- **Anti-Goals:** Blurry raster icons on Retina displays, broken baseline alignment between menu bar icon and percentage text, or losing health-color tinting (amber `≤ 50%`, red `≤ 20%`).

## Constraints
- macOS 14+ (`AppKit` + `SwiftUI`), Swift 6, zero third-party dependencies, no resource bundle changes required in `scripts/bundle.sh`.

## Approaches Considered
1. **Shared Vector Paths in Swift / CoreGraphics (Picked):** Define Gemini sparkle and OpenAI 6-petal knot once via CoreGraphics/SwiftUI vector paths, rendered as SwiftUI views in the popover and as Retina-drawn tinted `NSImage` attachments (`NSTextAttachment`) in `NSStatusItem.button.attributedTitle`. Zero bundle-resource complexity; works identically in `swift run` and `TokenUsage.app`.
2. **Bundled SVG/PDF Assets via SwiftPM Resources:** Standard image files, but adds SwiftPM resource bundle copying in `scripts/bundle.sh` for two simple geometric icons.

## Design Decisions
- **Menu bar strip:** Renders `[Gemini logo] 32% · [OpenAI logo] 90%` (or `--` when unavailable) using `NSTextAttachment` with a 12×12pt vector-drawn `NSImage` vertically centered to the 12pt monospaced-digit font cap-height, tinted per segment using `QuotaHealth.statusBarNSColor` (normal label color `> 50%`, amber `21...50%`, red `≤ 20%`, muted secondary when unavailable).
- **Popover provider headers:** Replace the 7pt colored circle with a 14×14pt `ProviderLogoView` tinted with the provider's accent color (Gemini green, Codex blue).
- **Unified header buttons (`↻` and `⋯`):** Both use one shared `HeaderIconChrome` view (`26×26pt`, 6pt continuous rounded rectangle, subtle translucent fill + `1pt` subtle border, hover brighten, `.focusEffectDisabled()`) styled with `.buttonStyle(.plain)` (and `.menuStyle(.button)` + `.menuIndicator(.hidden)` on the `Menu`) so both buttons are pixel-identical in size, padding, border, and alignment with zero blue focus ring.
- **What's left to the builder:** Exact CoreGraphics control-point geometry for the two marks, `NSTextAttachment.bounds` vertical offset tuning for crisp menu bar baseline alignment, and unit test verifying `ProviderLogoImageRenderer` produces non-empty tinted `NSImage`s at expected sizes plus `UsageFormatters` percentage-only helper (`"32%"` / `"--"`).
