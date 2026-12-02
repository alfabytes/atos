# Official OpenAI & Google Gemini Brand Logos — Short Design

**Date:** 2026-12-02
**Project:** `/Users/tentanganakbahagia/.t3/projects/token-usage`
**Status:** Ready for approval

---

## Intent & Why
Replace the hand-approximated geometric marks in `ProviderLogos.swift` with the **exact official OpenAI blossom SVG path** and **exact official 4-color Google Gemini sparkle**, rendered in official brand colors (**Option A**) in both the macOS menu bar and popover headers.

## Goals, Non-Goals & Anti-Goals
- **Goals:**
  - Exact 24×24 official OpenAI blossom filled vector path (`M22.282 9.821...`), rendered crisp monochrome (`NSImage.isTemplate = true` in menu bar, `.primary` in popover).
  - Exact 24×24 official Google Gemini cubic-bezier sparkle (`M12 0C12 6.627 17.373 12 24 12...`), rendered with the official 4-color Google radial blend (`#3186FF` blue, `#FC413D` red, `#FBBC04` yellow, `#00B95C` green) in both menu bar (`isTemplate = false`) and popover.
  - Keep menu bar percentage text (`32%`, `90%`, `--`) tinted by `QuotaHealth.statusBarNSColor` (normal / amber ≤ 50% / red ≤ 20% / muted unavailable).
  - Restore VoiceOver accessibility label (`Gemini 32%, Codex 90%`) on `NSStatusItem.button` and use `flipped: true` in `NSImage` drawing so SVG Y-down coordinates render identically in AppKit and SwiftUI.
- **Non-Goals:** Changing popover layout, header buttons, data collection, or adding external icon files/SwiftPM resource bundles.
- **Anti-Goals:** Blurry icons on Retina displays, SVG arc parsing bugs distorting the OpenAI blossom, or losing health-color contrast on menu bar `%` numbers.

## Approaches Considered
1. **Embedded Native SVG Path Parser / Vector Commands in Swift (Picked):** Convert/parse the exact official 24×24 OpenAI SVG path (including elliptical SVG `a`/`A` arcs converted cleanly to cubic Beziers / `CGPath` arcs) and Gemini cubic-bezier path directly into `CGPath` + CoreGraphics/SwiftUI radial gradients. Zero extra assets, zero bundle changes, razor-sharp at any DPI, and unit-testable in `TokenUsageCore`!
2. **Bundled SVG/PNG Asset Files:** Adds SwiftPM resource bundle copying to `scripts/bundle.sh` and extra packaging complexity.

## What's Left to the Builder
- Putting a lightweight, tested `SVGPathParser` (handling `M`, `L`, `H`, `V`, `C`, `A`, `Z` and relative lowercase forms) in `TokenUsageCore` (so the exact OpenAI & Gemini SVG `d` strings are preserved verbatim and unit-tested for non-empty valid `CGPath` bounds in `0...24`!).
- Rendering the 4-color Gemini radial gradient blend in both SwiftUI (`ProviderLogoView`) and CoreGraphics (`ProviderLogoRenderer.menuBarImage`).
- Rebuilding and ad-hoc signing `build/TokenUsage.app`.
