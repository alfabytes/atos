# Official OpenAI & Google Gemini Brand Logos Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the hand-approximated provider icons with the exact official 24×24 OpenAI blossom SVG path and exact official 4-color Google Gemini sparkle in both the macOS menu bar and popover headers (Option A), while restoring status bar VoiceOver labels and unified Y-down coordinate orientation.

**Architecture:** Add a self-contained, tested `SVGPathParser` (supporting `M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `A/a`, `Z/z` with W3C elliptical-arc-to-cubic-Bezier conversion) and verbatim official 24×24 SVG `d` strings (`BrandLogoSVG`) in `TokenUsageCore`. Consume those parsed `CGPath`s in `TokenUsage/Views/ProviderLogos.swift` to draw the 4-color Google radial-gradient Gemini sparkle and filled OpenAI blossom identically across SwiftUI (`ProviderLogoView`) and AppKit (`NSImage(size:flipped:true)`).

**Tech Stack:** Swift 6.4 (SwiftPM, macOS 14+), `CoreGraphics`, `AppKit`, `SwiftUI`, Swift Testing (`swift test --disable-xctest --enable-swift-testing`). Zero third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-02-official-brand-logos-design.md`

## Global Constraints

- macOS 14+ (`arm64`), Swift 6, zero third-party dependencies, no SwiftPM resource bundles.
- Official SVG `d` paths preserved verbatim for OpenAI blossom and Google Gemini sparkle (`24×24` viewBox).
- Option A color rules: Gemini always renders its 4-color Google radial blend (`#3186FF`, `#FC413D`, `#FBBC04`, `#00B95C`); OpenAI blossom renders monochrome template (`isTemplate = true` in menu bar, `.primary` in popover); menu bar `%` text continues to tint via `QuotaHealth.statusBarNSColor` (normal / amber ≤ 50% / red ≤ 20% / muted unavailable).
- `NSImage` drawing uses `flipped: true` so SVG Y-down coordinates render identically in AppKit and SwiftUI without vertical mirroring.

## Review Focus

1. **Compact SVG number and arc-flag tokenization** — The official OpenAI `d` string contains compact tokens like `-.516-4.91`, `.08.08`, and `0 0 1-.033.062`; `SVGPathParser` must parse adjacent decimals and 1-digit arc flags (`largeArc`, `sweep`) without requiring whitespace (pinned in Task 1).
2. **SVG elliptical arc (`a`/`A`) accuracy & open center hexagon** — Converting the OpenAI `a` arcs to cubic Beziers must preserve the interlocking bands and keep the center `(12, 12)` hexagonal hole unfilled (pinned in Task 1).
3. **Gemini 4-color radial blend visibility at 13pt** — All four Google brand colors (`#3186FF` base + `#FC413D` top + `#FBBC04` left + `#00B95C` bottom) must clip strictly inside the Gemini cubic-bezier sparkle and render with `isTemplate = false` in the menu bar so macOS doesn't flatten it to monochrome (pinned in Task 2).
4. **Menu bar VoiceOver label & template attachment tinting** — `statusItem.button` must expose a readable accessibility label (e.g., `"Gemini 32%, Codex 90%"`) and set `.foregroundColor` on the template attachment run (pinned in Task 2).
5. **Zero regression in existing 27 unit tests and `.app` signing** — Full `swift test` and `scripts/bundle.sh` + `codesign --verify` must pass cleanly (pinned in Task 2).

---

## File Structure

- Create: `Sources/TokenUsageCore/Support/SVGPathParser.swift` — `BrandLogoSVG` constants + `SVGPathParser.parse(_:in:)` converting SVG `d` strings into `CGPath`.
- Test: `Tests/TokenUsageCoreTests/SVGPathParserTests.swift` — Unit tests verifying Gemini & OpenAI SVG bounding boxes, center-hole winding, and compact arc tokenization.
- Modify: `Sources/TokenUsage/Views/ProviderLogos.swift` — Render exact `BrandLogoSVG` paths with 4-color Gemini radial blend and monochrome filled OpenAI blossom (`flipped: true`).
- Modify: `Sources/TokenUsage/Views/ProviderSectionView.swift` — Use official brand `ProviderLogoView(providerID:size:)` (15pt) in provider headers.
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift` — Render 13pt Option A brand logos in menu bar and set `button.setAccessibilityLabel(...)`.

---

### Task 1: SVG Path Parser & Verbatim Official Brand Paths in `TokenUsageCore`

**Files:**
- Create: `Sources/TokenUsageCore/Support/SVGPathParser.swift`
- Test: `Tests/TokenUsageCoreTests/SVGPathParserTests.swift`

**Interfaces:**
- Consumes: `CoreGraphics`, `Foundation`.
- Produces:
  - `public enum BrandLogoSVG`: `public static let geminiPathData: String`, `public static let openAIPathData: String`, `public static let viewBoxSize: CGFloat = 24`.
  - `public enum SVGPathParser`: `public static func parse(_ d: String) -> CGPath` and `public static func parse(_ d: String, viewBox: CGFloat, into rect: CGRect) -> CGPath`.

- [ ] **Step 1: Write failing tests in `Tests/TokenUsageCoreTests/SVGPathParserTests.swift`**

```swift
import CoreGraphics
import Testing
@testable import TokenUsageCore

@Test func geminiSVGPathHasExact24x24BoundsAndFillGeometry() {
    let path = SVGPathParser.parse(BrandLogoSVG.geminiPathData)
    let box = path.boundingBoxOfPath
    #expect(!box.isEmpty)
    #expect(abs(box.minX - 0) < 0.05)
    #expect(abs(box.minY - 0) < 0.05)
    #expect(abs(box.width - 24) < 0.05)
    #expect(abs(box.height - 24) < 0.05)
    #expect(path.contains(CGPoint(x: 12, y: 12)))
    #expect(!path.contains(CGPoint(x: 1, y: 1)))
}

@Test func openAISVGPathHasValid24x24BoundsAndOpenHexagonalCenter() {
    let path = SVGPathParser.parse(BrandLogoSVG.openAIPathData)
    let box = path.boundingBoxOfPath
    #expect(!box.isEmpty)
    #expect(box.minX >= -0.5 && box.maxX <= 24.5)
    #expect(box.minY >= -0.5 && box.maxY <= 24.5)
    #expect(box.width > 20 && box.height > 22)
    // Interlocking outer blossom must be filled while the center hexagon remains hollow
    #expect(!path.contains(CGPoint(x: 12, y: 12), using: .evenOdd))
    #expect(!path.contains(CGPoint(x: 12, y: 12), using: .winding))
    #expect(path.contains(CGPoint(x: 12, y: 23.2), using: .winding))
}

@Test func svgParserHandlesCompactNumbersAndArcFlagsWithoutSpaces() {
    let compact = "M2.34 7.896a4.5 4.5 0 012.366-1.973v5.677a.08.08 0 01-.071 0z"
    let path = SVGPathParser.parse(compact)
    let box = path.boundingBoxOfPath
    #expect(!box.isEmpty)
    #expect(!box.minX.isNaN && !box.maxY.isNaN)
    #expect(box.width > 1.5 && box.height > 4.0)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --disable-xctest --enable-swift-testing --filter SVGPathParserTests`
Expected: FAIL (`cannot find 'SVGPathParser' in scope`).

- [ ] **Step 3: Implement `Sources/TokenUsageCore/Support/SVGPathParser.swift`**

Implement:
- `BrandLogoSVG.geminiPathData` (`M12 0C12 6.627 17.373 12 24 12C17.373 12 12 17.373 12 24C12 17.373 6.627 12 0 12C6.627 12 12 6.627 12 0Z`)
- `BrandLogoSVG.openAIPathData` (verbatim Simple Icons 24×24 OpenAI blossom `d` string)
- `SVGPathParser`: scanner supporting `M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `A/a`, `Z/z`, implicit repeated commands (after `M`/`m` becomes `L`/`l`), compact signed/decimal numbers, single-digit arc flags (`0`/`1`), and exact W3C SVG F.6.5/F.6.6 elliptical-arc-to-cubic-Bezier conversion.
- `parse(_ d: String, viewBox: CGFloat, into rect: CGRect)` scaling uniformly into `rect` centered at `(rect.midX, rect.midY)`.

- [ ] **Step 4: Run test suite to verify it passes**

Run: `swift test --disable-xctest --enable-swift-testing`
Expected: PASS (30/30 tests green).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Support/SVGPathParser.swift Tests/TokenUsageCoreTests/SVGPathParserTests.swift
git commit -m "feat: add SVGPathParser and verbatim official OpenAI and Gemini SVG paths"
```

---

### Task 2: Render Official Brand Logos in Menu Bar & Popover + Rebuild Bundle

**Files:**
- Modify: `Sources/TokenUsage/Views/ProviderLogos.swift`
- Modify: `Sources/TokenUsage/Views/ProviderSectionView.swift`
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift`

**Interfaces:**
- Consumes: Task 1 (`BrandLogoSVG`, `SVGPathParser`), `ProviderID`, `QuotaHealth`, `UsageFormatters.menuBarValueSegment(snapshot:)`.
- Produces: Option A official brand logos in both menu bar (`NSStatusItem`) and popover (`ProviderSectionView`), plus VoiceOver accessibility label on `statusItem.button`.

- [ ] **Step 1: Update `Sources/TokenUsage/Views/ProviderLogos.swift`**

- Replace hand-drawn shapes with `SVGPathParser.parse(BrandLogoSVG.geminiPathData, viewBox: 24, into: rect)` and `SVGPathParser.parse(BrandLogoSVG.openAIPathData, viewBox: 24, into: rect)`.
- `ProviderLogoView(providerID: ProviderID, size: CGFloat)`:
  - `.gemini`: clip 4-color Google radial blend (`#3186FF` base + `#FC413D` top `(0.5, 0.1)` + `#FBBC04` left `(0.15, 0.5)` + `#00B95C` bottom `(0.5, 0.9)`) to `GeminiBrandShape()`.
  - `.codex`: `OpenAIBrandShape().fill(Color.primary)`.
- `ProviderLogoRenderer.menuBarImage(for providerID: ProviderID, size: CGFloat = 13) -> NSImage`:
  - Uses `NSImage(size: NSSize(width: size, height: size), flipped: true)`.
  - `.gemini`: clips `ctx` to `geminiPath`, fills `#3186FF` base, then draws the 3 radial `CGGradient`s (`#FC413D`, `#FBBC04`, `#00B95C` fading to alpha 0); sets `image.isTemplate = false`.
  - `.codex`: fills `openAIPath` with `.black` (`ctx.fillPath()`); sets `image.isTemplate = true` so macOS renders crisp white in dark menu bars and black in light menu bars.

- [ ] **Step 2: Update `Sources/TokenUsage/Views/ProviderSectionView.swift`**

Replace `ProviderLogoView(providerID: providerID, size: 14, color: providerID.accentColor)` with `ProviderLogoView(providerID: providerID, size: 15)`.

- [ ] **Step 3: Update `Sources/TokenUsage/App/TokenUsageApp.swift`**

- Update `makeMenuBarTitle(snapshots:)` to attach `ProviderLogoRenderer.menuBarImage(for: providerID, size: 13)` (with `iconYOffset = (font.capHeight - 13) / 2.0`), setting `.foregroundColor: NSColor.labelColor` on the attachment run for template consistency, followed by `" \(seg.text)"` tinted by `seg.health.statusBarNSColor`.
- In `updateStatusBarTitle(snapshots:)`, set `statusItem?.button?.setAccessibilityLabel(...)` (e.g., `"Gemini 32%, Codex 90%"`).

- [ ] **Step 4: Run full test suite, bundle release app, and verify codesign**

Run:
```bash
swift test --disable-xctest --enable-swift-testing
./scripts/bundle.sh
codesign --verify --deep --strict build/TokenUsage.app
```
Expected: 30/30 tests pass, `build/TokenUsage.app` builds cleanly, `codesign --verify` exits 0.

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsage/Views/ProviderLogos.swift Sources/TokenUsage/Views/ProviderSectionView.swift Sources/TokenUsage/App/TokenUsageApp.swift
git commit -m "feat: render official 4-color Gemini and OpenAI blossom brand logos"
```
