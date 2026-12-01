# Token Usage — macOS Menu Bar App Design

**Date:** 2026-12-02
**Project:** `/Users/tentanganakbahagia/.t3/projects/token-usage`
**Status:** Draft (pending builder review & user approval)

---

## 1. Intent & Why

The user runs **Codex** and **Gemini (Antigravity)** daily through **T3 Code** and wants continuous, glanceable visibility into:
- Remaining **5-hour and weekly subscription limits** (percentage left),
- **Time remaining until each limit resets**, and
- **Daily and weekly token usage** across models.

Checking quotas today requires opening T3 Code's usage view or running interactive CLI commands (`/usage`, `/status`). Having a quiet, always-on macOS menu bar app eliminates surprise rate-limit hits mid-task and lets the user pace work across providers at a glance.

The visual feel combines two references provided by the user:
1. **Scaler (Bandwidth Monitor)** — native dark macOS menu bar popover with clean typography, crisp divider rhythm, quick header controls, and optional smooth area sparklines.
2. **Gemini Usage Card** — circular progress rings, clear `% left` readouts, and `Resets in Xd Yh` / `Xh Ym` countdowns.

---

## 2. Goals, Non-Goals, and Anti-Goals

### Goals
- Always-available macOS menu bar utility (`LSUIElement = true`, no Dock icon) displaying compact remaining percentages (e.g. `G 48% · C 100%`).
- Popover showing **minimal layout by default**: per-provider 5-hour and weekly limit rings, `% left`, live reset countdowns, and daily + 7-day token totals.
- Optional **Show Charts** toggle (off by default) that reveals a 7-day daily token usage area sparkline under each provider (Scaler-inspired).
- Expandable per-model token breakdown inside each provider section (e.g., `gemini-4-neon`, `gemini-4-hydrogen`, `gpt-6.2-sol`).
- Zero token spend to poll limits and usage; 100% local, read-only access to existing CLI tools and local logs/databases.
- Clean provider abstraction so additional providers (e.g., Claude) can be added later without redesigning the UI or polling engine.

### Non-Goals (v1)
- Cross-platform support (Windows / Linux).
- API key billing / dollar-cost calculation or web scraping of provider dashboards.
- Modifying T3 Code, Codex, or Antigravity state, config, or auth files.
- Interactive prompts, chat, or model switching from the menu bar app.
- Push notifications / desktop alert banners (v1 relies on color-tinted menu bar text and rings; notifications can be added later).

### Anti-Goals (What would make this a failure)
- High memory or CPU overhead (must stay lightweight like a native utility, targeting < 40 MB RAM idle and negligible CPU between polls).
- Blocking the main thread or freezing the popover when a CLI subprocess (`codex` or `agy`) is slow or offline.
- Consuming AI tokens or triggering billable requests while refreshing quota.
- Crashing or showing blank UI if one provider is unavailable, logged out, or its local DB is temporarily locked by T3 Code.
- Cluttering the menu bar wide enough to disappear behind the MacBook notch.

---

## 3. Constraints & Target Environment

- **OS / Architecture:** macOS on Apple Silicon (`arm64`, macOS 14+ / current machine runs macOS with Swift 6.4.2).
- **Toolchain:** Built using **Swift Package Manager (`swift build`)** with Apple Command Line Tools (`/Library/Developer/CommandLineTools`)—**no full Xcode installation is present or required**.
- **Available System Frameworks:** `AppKit`, `SwiftUI`, `Charts`, `ServiceManagement`, and `SQLite3` (C library `libsqlite3`), all verified present in the installed macOS SDK.
- **Installed Provider CLIs:**
  - `agy` at `~/.local/bin/agy` (Antigravity CLI)
  - `codex` at `/opt/homebrew/bin/codex` (Codex CLI v0.172.0)
  - Note: GUI `.app` bundles launched via Finder/Login Items do not inherit interactive shell `PATH` (e.g. `/opt/homebrew/bin`, `~/.local/bin`). The app must resolve binary paths explicitly (checking common locations plus optional user overrides) rather than assuming `PATH`.
- **Multi-Account Reality in T3 Code:** T3 Code on this machine currently has `codex`, `antigravity`, and `antigravity_2`.
  - Token usage in `~/.t3/userdata/statev2.sqlite` covers **both** `antigravity` and `antigravity_2` automatically.
  - **v1 scope call (agent call):** Antigravity is modeled as a single provider with a single active quota group (`Gemini Models`) polled from the active `agy` CLI profile. Token counts from `statev2.sqlite` aggregate all `antigravity%` profiles (with per-profile subtotals visible inside the expanded breakdown). `"Claude and GPT models"` inside `agy`'s output and multi-profile `agy` quota polling are deferred out of v1 so the data model stays a clean flat `[QuotaWindow]` per provider and the menu bar stays compact (`G XX% · C XX%`).

---

## 4. Approaches Considered

| Approach | Summary | Trade-offs |
|---|---|---|
| **1. Native macOS App in Swift / SwiftUI (Picked)** | Pure SwiftPM macOS app using `AppKit` (`NSStatusItem` / `NSPopover`) + `SwiftUI` + `Charts` + `libsqlite3` + `Foundation.Process`, packaged into a standalone `TokenUsage.app` bundle. Zero third-party dependencies. | macOS-only; UI changes are in SwiftUI rather than HTML/CSS. Best native vibrancy, crisp typography, lowest RAM (~15–25 MB), instant startup, builds directly with installed Command Line Tools. |
| **2. Tauri v2 Tray App (Rust + WebView)** | Rust backend for tray, SQLite, and CLI subprocesses; HTML/CSS/TypeScript popover UI. | Heavier two-toolchain build (Rust + Node), ~40–60 MB RAM, slightly less seamless native macOS popover arrow & vibrancy. Better only if web-tech UI or cross-platform support is needed. |
| **3. Script Plugin (Python/Node + SwiftBar)** | Lightweight script outputting text rows to SwiftBar. | Fastest to prototype, but cannot render custom circular progress rings, sleek dark card layout, or toggleable Scaler-style sparkline charts. |

**Decision:** User selected **Approach 1 (Native macOS App in Swift / SwiftUI)** for its native macOS look and minimal background footprint.

---

## 5. User Experience & Visual Design

### 5.1 Menu Bar Strip (Always Visible)
- Style: **Compact percentages** (user decision).
- Format: `G 48% · C 100%` using tabular monospaced numerals so widths don't jitter when numbers change.
- **Which percentage shows per provider:** The **lowest (most constrained)** remaining percentage across that provider's active windows (e.g., `min(5h remaining %, weekly remaining %)`), so whichever cap is closer immediately surfaces.
- **Color tinting** (using standard semantic thresholds — agent proposal):
  - `> 50%` left: normal label color (or subtle green tint on indicator)
  - `20%–50%` left: amber/warning tint
  - `< 20%` left: red/destructive tint
  - Error / unavailable: muted `--` (e.g. `G -- · C 100%`)
- Clicking the menu bar item toggles the anchored popover; right-clicking (optional) or clicking `⋯` opens quick settings.

### 5.2 Popover Layout
- Width: ~320–340 pt, native dark-friendly translucent popover surface (respects macOS appearance, looking crisp in Dark Mode like both reference screenshots).
- **Header:**
  - Title: `Token Usage`
  - Subtitle: `Updated just now` / `Updated 1m ago` (or `Refreshing…` spinner while polling)
  - Right controls: **Manual Refresh (`↻`)** button and **Menu (`⋯`)** button.
- **Provider Sections** (stacked with subtle horizontal dividers; **Gemini Models** first, **Codex** second):
  - **Section Header:** Colored status dot + Provider name (`Gemini Models`, `Codex (Plus)` — plan name when reported) + clickable disclosure chevron to toggle per-model token breakdown.
  - **Quota Rows (always shown when available):**
    - Row 1: `Weekly limit` + secondary line `Resets in 6d 17h` on left; `83% left` + 20pt circular progress ring on right.
    - Row 2: `5h limit` + secondary line `Resets in 3h 11m` on left; `48% left` + 20pt circular progress ring on right.
    - Progress ring color reflects health (`> 50%` provider accent/green, `20–50%` amber, `< 20%` red).
    - If a window has already reset or reports epoch zero (`1970-01-01T00:00:00Z` when unused), show `Ready` / `Full` instead of a nonsensical countdown.
  - **Token Summary Strip (minimal default — always shown):**
    - Compact pill/bar showing `Daily: 1.8M tok` and `Weekly: 9.4M tok` (formatted cleanly as `K` / `M` / `B` with 1 decimal place).
    - **Token Definition (verified & agent call):** Total tokens = `inputTokens + outputTokens`. Verified against both local sources: in both `statev2.sqlite` (Antigravity) and `~/.codex/sessions/` (Codex), `inputTokens` already includes `cachedInputTokens`, and `outputTokens` already includes `reasoningTokens` (confirmed: `outputTokens >= reasoningTokens` on 100% of completed turns, and Codex's `total_tokens == input_tokens + output_tokens`). Using `inputTokens + outputTokens` therefore matches provider totals without double-counting; cached/reasoning splits can be shown as secondary detail in the expanded view.
  - **Optional 7-Day Sparkline Chart (hidden by default; user decision):**
    - Controlled by a persistent **Show Charts** toggle in the `⋯` menu (default: `false`).
    - When enabled, renders a smooth area sparkline (~48 pt tall) below the quota rows showing daily token totals across the last 7 local calendar days, with a subtle header (`7-day tokens` on left, `peak 2.4M/d` on right), styled cleanly like Scaler's filled area graphs.
  - **Expandable Per-Model Breakdown (collapsed by default — agent call):**
    - Clicking the provider header expands a compact table of models used in the last 7 days (e.g. `gemini-4-neon`, `gemini-4-hydrogen`, `gpt-6.2-sol`) showing Today and 7d token totals for each model.
    - If multiple Antigravity accounts exist in `statev2.sqlite` (`antigravity`, `antigravity_2`), the expanded view can also note per-profile token totals cleanly.
- **Footer:**
  - Left: `Auto-refresh · 2m` (or `Paused` if paused)
  - Right: `Quit` button.

### 5.3 Menu (`⋯`) Actions (agent proposal)
- **Show 7-Day Charts** (checkmark toggle, default OFF, persisted in `UserDefaults`)
- **Refresh Interval:** `1 min` / `2 min` (default) / `5 min` / `Paused` (persisted in `UserDefaults`)
- **Launch at Login** (toggle via `SMAppService.mainApp` when running from a `.app` bundle, gracefully disabled with tooltip if run as a raw debug binary)
- Separator
- **Refresh Now** (`⌘R`)
- **Quit Token Usage** (`⌘Q`)

---

## 6. Data Sources & Architecture

All data collection is **100% local, read-only, and zero-token-cost**. Each provider implements a common `UsageProvider` protocol so adding new providers (e.g., Claude) later only requires adding one conforming collector.

### 6.1 Gemini / Antigravity Provider
1. **Live Subscription Limits & Reset Times:**
   - Execute: `<agy_bin> --print /usage --output-format json` (with a 15-second timeout, off the main thread).
   - Verified stdout format: a **single JSON object** (not NDJSON) with zero token spend (`"usage": {"total_tokens": 0}`).
   - Verified JSON shape:
     - Top-level `status`: `"SUCCESS"` on success; any non-zero exit code, non-`"SUCCESS"` status, or missing `command.data.groups` is treated as an error/logged-out state (preserving last known snapshot as stale if one exists, or displaying an unavailable state with the error summary).
     - `command.data.groups[]`: array of `{ "name": String, "buckets": [...] }`. Filter for `name == "Gemini Models"` (v1 ignores `"Claude and GPT models"`).
     - Each bucket in `buckets[]` provides:
       - `window`: `"weekly"` or `"5h"` (match by `window` string, not array order)
       - `remaining_fraction`: `Double` (`0.0...1.0`, display as `max(0, min(100, Int((fraction * 100).rounded())))`)
       - `reset_time`: ISO-8601 UTC string (`"2026-12-08T10:18:19Z"`; epoch zero `"1970-01-01T00:00:00Z"` means no active timer / ready)
2. **Daily, Weekly & Per-Model Token Usage:**
   - Read-only SQLite query against `~/.t3/userdata/statev2.sqlite` opened with `SQLITE_OPEN_READONLY` and `sqlite3_busy_timeout` of 2000 ms (handles concurrent T3 Code WAL writes safely).
   - **Verified table & column details:**
     - `t.completed_at` is an **ISO-8601 UTC text string** (e.g. `"2026-12-01T17:13:50.327Z"`), so lexicographical comparison (`t.completed_at >= ?`) against a UTC ISO-8601 cutoff string works cleanly.
     - `pt.provider` values are `"antigravity"` and `"antigravity_2"` (filter `pt.provider LIKE 'antigravity%'`).
     - `t.payload_json` -> `$.turnTokenUsage` may be `NULL` on rare/partial turns (skip or coalesce to `0`), and `$.turnTokenUsage.models[0]` can be `NULL` on older rows. Always resolve model name as `COALESCE(json_extract(t.payload_json, '$.turnTokenUsage.models[0]'), r.model, 'unknown')`, joining via `orchestration_v2_projection_runs` (`$.modelSelection.model` on `provider_thread_id` / `run_attempt_id`).
     - Extract `inputTokens`, `cachedInputTokens`, `outputTokens`, `reasoningTokens` (with `COALESCE(..., 0)`). Total = `inputTokens + outputTokens`.
   - Buckets timestamps into the user's **local calendar days** for `Today`, `7-day total`, 7-day daily series, and per-model/per-profile totals.

### 6.2 Codex Provider
- **Why Codex reads `~/.codex/sessions/` instead of `statev2.sqlite`:** Verified directly on this machine—T3 Code's `statev2.sqlite` only records 1 historical Codex turn (Nov 23), whereas T3 Code and the Codex CLI write all active Codex turns (including today's sessions) into `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` (which is also the exact source T3 Code's own `usage-scan-cache-v17.json` scans). Reading `~/.codex/sessions/` therefore captures 100% of Codex usage (both via T3 Code and standalone CLI) without double-counting.
1. **Live Subscription Limits & Reset Times:**
   - Spawn `<codex_bin> -s read-only -a never app-server` (read-only sandbox, never asks approval, off main thread, 15-second timeout).
   - **Verified JSON-RPC handshake:** Pipelining both lines over stdin works on Codex CLI v0.172.0, and waiting for `id == 1` before sending `id == 2` is equally safe (builder may send `initialize` -> read response `id == 1` -> send `account/rateLimits/read` -> read response `id == 2`, ignoring any interleaved server notifications like `remoteControl/status/changed`):
     1. `{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"token-usage","version":"1.0"}}}`
     2. `{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}`
   - Verified response shape for `id == 2` (**camelCase**):
     - `result.rateLimits.planType`: optional `String` (e.g. `"plus"`)
     - `result.rateLimits.primary` & `result.rateLimits.secondary`: both optional objects (`{ "usedPercent": Double, "windowDurationMins": Int, "resetsAt": Int }`). Match windows by `windowDurationMins` (`<= 360` -> 5h window, `>= 1440` -> weekly window) rather than assuming `primary` is always 5h.
     - Remaining % = `max(0, min(100, Int((100.0 - usedPercent).rounded())))`.
   - Terminate the subprocess cleanly after reading response `id == 2` (never leave an idle `codex app-server` running between polls).
   - **Fallback:** If `codex app-server` times out or fails, fall back to the latest non-null `payload.rate_limits` object on `event_msg` (`payload.type == "token_count"`) in the newest `~/.codex/sessions/` file and mark the snapshot as cached/stale. Verified JSONL `payload.rate_limits` fields are **snake_case**:
     - `plan_type` (`String?`)
     - `primary` / `secondary`: optional objects with `used_percent` (`Double`), `window_minutes` (`Int`), `resets_at` (`Int` Unix epoch seconds).
2. **Daily, Weekly & Per-Model Token Usage:**
   - Scan `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` for uncompressed `.jsonl` files modified within the last 8 days (covering multi-day sessions started earlier that still logged turns in the last 7 days).
   - **v1 `.zst` policy (agent call):** Skip `.jsonl.zst` archives in v1 to preserve strictly zero third-party dependencies (verified on disk: Codex only compresses sessions older than ~7 days, so recent 7-day sessions are uncompressed `.jsonl`).
   - Stream line-by-line to keep memory low (rollout files can be 5–15 MB):
     - Track active model from `turn_context` (`payload.model`).
     - On each `event_msg` where `payload.type == "token_count"`: guard against `payload.info == null`. Exact token fields inside `payload.info.total_token_usage` and `payload.info.last_token_usage` are `input_tokens`, `cached_input_tokens`, `cache_write_input_tokens`, `output_tokens`, `reasoning_output_tokens`, `total_tokens`.
     - Compute token deltas from `total_token_usage` whenever `total_tokens` strictly increases over the previous seen cumulative total in that file (falling back to `last_token_usage` on first event or counter reset) to avoid double-counting duplicate telemetry events. Total = `input_tokens + output_tokens` (matches `total_tokens`).
     - Attribute each delta to the event's ISO-8601 `timestamp` converted to the user's local calendar day.
   - Cache parsed file summaries in memory keyed by `(filePath, mtime, fileSize)` so subsequent 2-minute refreshes only re-parse files that actually changed.

### 6.3 Refresh, Timers, & Resilience
- **Polling:** Asynchronous background refresh every 2 minutes (configurable) plus on app launch, on popover open if last refresh > 30s ago, on wake from sleep (`NSWorkspace.didWakeNotification`), and on manual `↻` click.
- **Independent Provider Isolation:** Gemini and Codex fetch concurrently in parallel (`async let` / `TaskGroup`). A failure or timeout in one provider never blocks or clears the other.
- **Live Countdown Display:** Reset countdowns (`Resets in 3h 11m`) recompute from stored `Date` reset timestamps every 30 seconds (or when popover opens) without re-running CLI subprocesses.
- **Stale Data Handling:** If a refresh fails after prior success, keep displaying the last known values with a subtle warning indicator and error tooltip rather than wiping the display.

### 6.4 Binary Discovery & Packaging
- **Binary resolution order** (for `agy` and `codex`):
  1. Optional headless `UserDefaults` overrides (`agyBinaryPath`, `codexBinaryPath` — settable via `defaults write` and documented in `README.md`; **no Preferences window in v1**, agent call to keep the app popover-only and minimal)
  2. Standard install locations (`~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`)
  3. Fallback shell lookup (`PATH` / `/usr/bin/env`)
- **App Bundle:** Provide a simple build/package script (e.g., `scripts/bundle.sh`) that runs `swift build -c release`, assembles `build/TokenUsage.app` with `Info.plist` (`LSUIElement = true`, bundle identifier, app icon converted from `assets/icon.svg` or generated `.icns`), ad-hoc signs it (`codesign --force --deep --sign -`), and supports copying to `/Applications`.

---

## 7. What's Left to the Builder

The following implementation details are intentionally left to the builder (reasonable engineering choices that don't alter user-visible behavior):
- Exact Swift file/module organization inside the SwiftPM target (`Sources/TokenUsage/...` + unit test target `Tests/TokenUsageTests/...`).
- Exact SwiftUI layout constants (spacing, corner radii, font sizes, stroke widths) as long as they stay faithful to the approved minimal + toggleable sparkline mockup.
- Choosing between `MenuBarExtra` (SwiftUI) vs. `NSStatusItem` + `NSPopover` (AppKit) — note: `NSStatusItem` + `NSPopover` is preferred if colored attributed text in the menu bar (`G 48% · C 100%`) needs per-segment amber/red tinting, since `MenuBarExtra` labels render monochrome templates on macOS.
- Exact SQLite wrapper implementation (thin direct C `libsqlite3` wrapper, zero external dependencies).
- Unit test strategy (fixture JSON payloads for `agy` & `codex`, temporary SQLite DB fixture for T3 Code turns, JSONL rollout fixture for Codex delta deduplication, countdown & number formatter tests).

---

## 8. Summary of Agent Calls (for User Verification)

These defaults were chosen without asking separately; user can adjust any of them during approval:
1. **Menu bar percentage rule:** Show the lowest (most constrained) remaining % per provider (`min(5h, weekly)`), tinted amber at `≤ 50%` and red at `≤ 20%`.
2. **Token total definition:** Display `input + output` (where `input` already includes cached tokens, matching provider totals without double-counting); show cached/reasoning split inside the expanded details if helpful.
3. **Expandable per-model breakdown:** Collapsed by default; clicking a provider row reveals per-model Today and 7-day token counts.
4. **Auto-refresh:** Default every 2 minutes, configurable (`1m / 2m / 5m / Paused`) in the `⋯` menu, plus refresh on wake and manual `↻`.
5. **Multi-account & single quota group for Gemini (v1):** Aggregate `antigravity` + `antigravity_2` token counts from T3 Code's SQLite (with per-profile visibility in expanded view), and display the single `"Gemini Models"` quota group from the active `agy` profile (deferring `"Claude and GPT models"` and multi-account `agy` polling out of v1).
6. **Uncompressed `.jsonl` only for Codex 7-day scan (v1):** Skip older `.jsonl.zst` archives so the app stays strictly zero-dependency (recent 7-day sessions are uncompressed `.jsonl`).
7. **Headless binary path overrides:** Custom `agy` / `codex` paths are supported via `UserDefaults` (`agyBinaryPath`, `codexBinaryPath`), without an extra Preferences window in v1.
8. **No desktop notifications in v1** — visual tinting in the menu bar and rings only.
