# Provider Logos & Unified Header Controls Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace `G`/`C` text and colored dots with crisp Gemini sparkle and OpenAI/Codex knot vector logos in both the macOS menu bar and popover headers, and unify the popover's Refresh (`↻`) and Menu (`⋯`) buttons into identical 26×26 rounded-square icon controls with no focus ring.

**Architecture:** Add a percentage-only menu bar helper in `TokenUsageCore`, then implement a single CoreGraphics vector path renderer (`ProviderLogos.swift`) in `TokenUsage` shared by SwiftUI (`ProviderLogoView`) and AppKit (`NSStatusItem` `NSTextAttachment` Retina `NSImage`). Replace the mismatched native button/menu bezels in `PopoverRootView.swift` with one shared `HeaderIconChrome` view.

**Tech Stack:** Swift 6.4 (SwiftPM, macOS 14+), `AppKit`, `SwiftUI`, `CoreGraphics`, Swift Testing (`swift test --disable-xctest --enable-swift-testing`). Zero third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-02-provider-logos-and-header-ui-design.md`

## Global Constraints

- macOS 14+ (`arm64`), Swift 6, zero third-party dependencies, no SwiftPM resource bundle required.
- Tests run via `swift test --disable-xctest --enable-swift-testing`.
- Menu bar icons must render crisp at Retina scale, align vertically with 12pt monospaced-digit percentage text, and tint with `QuotaHealth.statusBarNSColor` (`labelColor` > 50%, `.systemOrange` 21–50%, `.systemRed` ≤ 20%, `.secondaryLabelColor` unavailable).
- Both header controls (`↻` and `⋯`) must have identical 26×26pt rounded-square chrome, hover feedback, and `.focusEffectDisabled()`.

## Review Focus

1. **Menu bar dark/light appearance & tinting** — `NSImage(size:flipped:drawingHandler:)` must draw with resolved `NSColor` (`isTemplate = false` when warning/critical orange/red so macOS does not strip tint to monochrome; `isTemplate = true` for `.healthy` so macOS automatically adapts to dark/light menu bar wallpaper!). (Pinned in Task 2.)
2. **Baseline vertical alignment of `NSTextAttachment` next to 12pt digits** — `attachment.bounds.origin.y` must center the 12pt glyph against `font.capHeight` so icons don't float high or sink low. (Pinned in Task 2.)
3. **Unavailable / empty-window provider formatting** — `menuBarValueSegment(snapshot:)` must return `("--", .unavailable)` when `snapshot` is `nil` or has empty `windows`. (Pinned in Task 1.)
4. **SwiftUI `Menu` native bezel leakage on macOS 14+** — Must use `.menuStyle(.button)` + `.buttonStyle(.plain)` + `.menuIndicator(.hidden)` + `.focusEffectDisabled()` so no native bezel or chevron leaks around `HeaderIconChrome`. (Pinned in Task 2.)
5. **Existing `menuBarSegment(providerID:snapshot:)` compatibility** — Keep existing formatter method and tests green alongside the new `menuBarValueSegment(snapshot:)`. (Pinned in Task 1.)

---

## File Structure

- Modify: `Sources/TokenUsageCore/Formatting/UsageFormatters.swift` — Add `menuBarValueSegment(snapshot:)`.
- Modify: `Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift` — Test `menuBarValueSegment(snapshot:)`.
- Create: `Sources/TokenUsage/Views/ProviderLogos.swift` — Shared Gemini sparkle & OpenAI/Codex knot vector paths, `ProviderLogoView`, and `ProviderLogoRenderer.menuBarImage(...)`.
- Modify: `Sources/TokenUsage/Views/PopoverRootView.swift` — Unified `HeaderIconChrome` for `↻` and `⋯` with `.focusEffectDisabled()`.
- Modify: `Sources/TokenUsage/Views/ProviderSectionView.swift` — Use `ProviderLogoView` (14pt) in provider section header.
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift` — Attach vector provider logos via `NSTextAttachment` in `makeMenuBarTitle(snapshots:)`.

---

### Task 1: Percentage-Only Menu Bar Formatter Helper

**Files:**
- Modify: `Sources/TokenUsageCore/Formatting/UsageFormatters.swift`
- Test: `Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift`

**Interfaces:**
- Consumes: `ProviderSnapshot`, `QuotaHealth`.
- Produces:
  - `UsageFormatters.menuBarValueSegment(snapshot: ProviderSnapshot?) -> (text: String, health: QuotaHealth)` returning `("\(lowest)%", snapshot.health)` when a window exists and `("--", .unavailable)` otherwise.

- [ ] **Step 1: Write failing test in `Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift`**

```swift
@Test func menuBarValueSegmentReturnsPercentOrPlaceholderWithoutPrefix() {
    let missing = UsageFormatters.menuBarValueSegment(snapshot: nil)
    #expect(missing.text == "--")
    #expect(missing.health == .unavailable)

    let emptyWindows = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: true,
        errorMessage: "offline"
    )
    let emptySeg = UsageFormatters.menuBarValueSegment(snapshot: emptyWindows)
    #expect(emptySeg.text == "--")
    #expect(emptySeg.health == .unavailable)

    let active = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [QuotaWindow(kind: .weekly, remainingPercent: 32, resetsAt: nil)],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    let activeSeg = UsageFormatters.menuBarValueSegment(snapshot: active)
    #expect(activeSeg.text == "32%")
    #expect(activeSeg.health == .warning)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --disable-xctest --enable-swift-testing --filter menuBarValueSegmentReturnsPercentOrPlaceholderWithoutPrefix`
Expected: FAIL (`type 'UsageFormatters' has no member 'menuBarValueSegment'`).

- [ ] **Step 3: Implement `menuBarValueSegment(snapshot:)` in `Sources/TokenUsageCore/Formatting/UsageFormatters.swift`**

Add `public static func menuBarValueSegment(snapshot: ProviderSnapshot?) -> (text: String, health: QuotaHealth)`.

- [ ] **Step 4: Run test suite to verify it passes**

Run: `swift test --disable-xctest --enable-swift-testing`
Expected: PASS (27/27 tests green).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Formatting/UsageFormatters.swift Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift
git commit -m "feat: add percentage-only menuBarValueSegment formatter for logo menu bar"
```

---

### Task 2: Provider Vector Logos, Unified Header Controls & Bundle Rebuild

**Files:**
- Create: `Sources/TokenUsage/Views/ProviderLogos.swift`
- Modify: `Sources/TokenUsage/Views/PopoverRootView.swift`
- Modify: `Sources/TokenUsage/Views/ProviderSectionView.swift`
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift`

**Interfaces:**
- Consumes: Task 1 (`UsageFormatters.menuBarValueSegment(snapshot:)`), `ProviderID`, `QuotaHealth`.
- Produces:
  - `ProviderLogoRenderer.menuBarImage(for providerID: ProviderID, health: QuotaHealth, size: CGFloat = 12) -> NSImage`
  - `ProviderLogoView(providerID: ProviderID, size: CGFloat, color: Color)`
  - Unified `HeaderIconChrome` in `PopoverRootView.swift`.

- [ ] **Step 1: Create `Sources/TokenUsage/Views/ProviderLogos.swift`**

Implement:
- `GeminiSparkleShape: Shape` (4-point curved star in a `0...24` normalized coordinate space matching the Gemini brand mark).
- `CodexKnotShape: Shape` (6-petal interlocking hexagonal OpenAI knot rendered cleanly via stroked/filled geometry in `0...24` normalized space so it stays crisp at 12pt and 14pt).
- `ProviderLogoView(providerID: ProviderID, size: CGFloat, color: Color)` rendering `GeminiSparkleShape` (filled) for `.gemini` and `CodexKnotShape` (stroked, `lineWidth: size * 0.11`, rounded caps/joins) for `.codex`.
- `ProviderLogoRenderer.menuBarImage(for providerID: ProviderID, health: QuotaHealth, size: CGFloat = 12) -> NSImage` using `NSImage(size: NSSize(width: size, height: size), flipped: false)` drawing the exact same `CGPath`s. Set `image.isTemplate = (health == .healthy)` (so macOS automatically adapts healthy icons to light/dark menu bar wallpapers) and `image.isTemplate = false` with `health.statusBarNSColor` for `.warning`, `.critical`, and `.unavailable`.

- [ ] **Step 2: Unify Refresh (`↻`) and Menu (`⋯`) buttons in `Sources/TokenUsage/Views/PopoverRootView.swift`**

Create a private `HeaderIconChrome<Content: View>` (`26×26`, `RoundedRectangle(cornerRadius: 6, style: .continuous)`, subtle translucent fill `0.06` / hover `0.13`, `1pt` `Color.primary.opacity(0.12)` stroke). Wrap both:
- Refresh `Button` with `.buttonStyle(.plain)` and `.focusEffectDisabled()`.
- `⋯` `Menu` with `.menuStyle(.button)`, `.buttonStyle(.plain)`, `.menuIndicator(.hidden)`, and `.focusEffectDisabled()`.

- [ ] **Step 3: Replace colored dots with `ProviderLogoView` in `Sources/TokenUsage/Views/ProviderSectionView.swift`**

Replace `Circle().fill(providerID.accentColor).frame(width: 7, height: 7)` with `ProviderLogoView(providerID: providerID, size: 14, color: providerID.accentColor)`.

- [ ] **Step 4: Render vector logos in `NSStatusItem` in `Sources/TokenUsage/App/TokenUsageApp.swift`**

Update `makeMenuBarTitle(snapshots:)` to build each segment as:
1. `NSTextAttachment` with `ProviderLogoRenderer.menuBarImage(for: providerID, health: seg.health, size: 12)` and `bounds = CGRect(x: 0, y: (font.capHeight - 12) / 2.0, width: 12, height: 12)`.
2. Thin space + `seg.text` (`" 32%"` / `" --"`) using `font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)` and `seg.health.statusBarNSColor`.
Separated by `"  "` / `" · "` with `.tertiaryLabelColor`.

- [ ] **Step 5: Verify build, full test suite, and release bundle**

Run:
```bash
swift test --disable-xctest --enable-swift-testing
./scripts/bundle.sh
codesign --verify --deep --strict build/TokenUsage.app
```
Expected: 27/27 tests pass, `build/TokenUsage.app` builds cleanly, `codesign --verify` exits 0.

- [ ] **Step 6: Commit**

```bash
git add Sources/TokenUsage/Views/ProviderLogos.swift Sources/TokenUsage/Views/PopoverRootView.swift Sources/TokenUsage/Views/ProviderSectionView.swift Sources/TokenUsage/App/TokenUsageApp.swift
git commit -m "feat: add Gemini and Codex vector logos and unify popover header buttons"
```
