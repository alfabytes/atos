# Token Usage macOS Menu Bar App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a lightweight native macOS menu bar app (`TokenUsage.app`) that displays compact remaining quota percentages (`G 48% · C 100%`) in the menu bar and opens a dark-friendly popover with 5-hour/weekly rings, live reset countdowns, daily/weekly token totals, expandable per-model breakdowns, and toggleable 7-day sparkline charts for Gemini (Antigravity) and Codex via T3 Code.

**Architecture:** Split the Swift Package Manager project into a testable core library (`TokenUsageCore`) and a thin macOS AppKit/SwiftUI menu bar executable (`TokenUsage`). `TokenUsageCore` contains provider-agnostic models, formatters, binary discovery, async timeout-bounded subprocess execution, two independent `UsageProvider` collectors (Gemini via `agy` + read-only `statev2.sqlite`; Codex via `codex app-server` + streaming cached `~/.codex/sessions/*.jsonl` scanner), and a `@MainActor` `UsageStore` managing parallel polling and stale preservation. `TokenUsage` wires `NSStatusItem` (for per-segment colored attributed text) to an `NSPopover` hosting SwiftUI views and Swift `Charts` sparklines, packaged via `scripts/bundle.sh` into a standalone `LSUIElement` `.app`.

**Tech Stack:** Swift 6.4 (SwiftPM, `swift-tools-version: 6.0`), macOS 14+ SDK (`AppKit`, `SwiftUI`, `Charts`, `ServiceManagement`, C `libsqlite3`), Swift Testing (`import Testing`, `@Test`, `#expect` — available in Command Line Tools without Xcode). Zero third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-02-token-usage-menubar-design.md`

## Global Constraints

- macOS `arm64`, minimum deployment target macOS 14.0 (`macOS(.v14)`).
- Must build and pass tests using `/Library/Developer/CommandLineTools` alone (`swift build`, `swift test` with Swift Testing — no `XCTest`, no full Xcode).
- Zero third-party Swift package dependencies; link only macOS system frameworks and `libsqlite3`.
- 100% local, read-only, zero-token-cost data collection; never write to `~/.t3/`, `~/.codex/`, or `~/.gemini/`.
- `LSUIElement = true` (no Dock icon); never block the main thread with subprocesses or file/SQLite I/O.
- Menu bar displays lowest remaining percentage per provider (`min(5h, weekly)`) with tabular monospaced digits (`G 48% · C 100%`), tinted amber at `<= 50%`, red at `<= 20%`, and muted `--` when unavailable.
- Popover is minimal by default (`showCharts = false` persisted in `UserDefaults`); 7-day sparkline charts appear only when toggled on in the `⋯` menu.
- Total tokens = `inputTokens + outputTokens` (verified: `input` includes cached tokens and `output` includes reasoning tokens in both sources).

## Review Focus

1. **Truncated trailing JSONL line or `payload.info == null` in `~/.codex/sessions/`** — Codex writes to active rollout files concurrently; malformed lines and null `info` must be skipped without aborting the file scan (pinned in Task 4).
2. **Duplicate or reset cumulative `total_token_usage` in Codex JSONL** — Repeated identical snapshots must add `0` delta, and a counter drop/reset must fall back to `last_token_usage` rather than producing negative or double-counted totals (pinned in Task 4).
3. **Epoch-zero (`1970-01-01T00:00:00Z`) or past reset timestamps** — Must render `"Ready"` instead of negative countdowns or `"56y"` (pinned in Task 1).
4. **Missing `statev2.sqlite`, `NULL` `turnTokenUsage`, or `NULL` `turnTokenUsage.models[0]`** — Missing DB must return an empty summary cleanly; null usage rows must be skipped; null `models[0]` must fall back to `orchestration_v2_projection_runs` model or `"unknown"` (pinned in Task 3).
5. **Subprocess hang, timeout, or single-provider failure** — Hung CLI must be terminated on timeout, healthy providers must still update in parallel, and a failed provider must preserve its previous snapshot marked stale instead of blanking out (pinned in Task 2 and Task 5).

---

## File Structure

- `Package.swift` — SwiftPM package defining `TokenUsageCore`, `TokenUsage`, and `TokenUsageCoreTests`.
- `Sources/TokenUsageCore/Models/UsageModels.swift` — Value types, `UsageProvider` protocol, `RefreshInterval`, and `QuotaHealth`.
- `Sources/TokenUsageCore/Formatting/UsageFormatters.swift` — Token count, countdown, relative-time, and menu-bar text formatters.
- `Sources/TokenUsageCore/Support/BinaryResolver.swift` — Binary path resolution with headless `UserDefaults` overrides (`agyBinaryPath`, `codexBinaryPath`).
- `Sources/TokenUsageCore/Support/ProcessRunner.swift` — Async `ProcessRunner` protocol and `SubprocessRunner` with timeout & termination guarantees.
- `Sources/TokenUsageCore/Providers/GeminiUsageParser.swift` — `agy --print /usage --output-format json` parser for `"Gemini Models"`.
- `Sources/TokenUsageCore/Providers/T3SQLiteReader.swift` — Read-only `libsqlite3` query for `~/.t3/userdata/statev2.sqlite`.
- `Sources/TokenUsageCore/Providers/GeminiProvider.swift` — `UsageProvider` combining `GeminiUsageParser` and `T3SQLiteReader`.
- `Sources/TokenUsageCore/Providers/CodexQuotaParser.swift` — Parsers for `codex app-server` camelCase JSON-RPC and JSONL snake_case `rate_limits` fallback.
- `Sources/TokenUsageCore/Providers/CodexSessionScanner.swift` — Cached streaming `.jsonl` scanner for `~/.codex/sessions/`.
- `Sources/TokenUsageCore/Providers/CodexProvider.swift` — `UsageProvider` combining `codex app-server` and `CodexSessionScanner`.
- `Sources/TokenUsageCore/Store/UsageStore.swift` — `@MainActor` `ObservableObject` store with parallel polling, persistence, stale handling, and countdown ticks.
- `Sources/TokenUsage/App/TokenUsageApp.swift` — AppKit `NSStatusItem` + `NSPopover` lifecycle, wake observer, and `SMAppService` Launch at Login helper.
- `Sources/TokenUsage/Views/PopoverRootView.swift` — Popover chrome (header, `↻`, `⋯` menu, provider list, footer).
- `Sources/TokenUsage/Views/ProviderSectionView.swift` — Provider header, quota rows, token summary strip, toggleable sparkline, expandable model/profile breakdown.
- `Sources/TokenUsage/Views/QuotaComponents.swift` — Circular progress ring, Swift `Charts` 7-day area sparkline, and health color helpers.
- `scripts/bundle.sh` — Release build, `.app` assembly, `Info.plist` (`LSUIElement`), `.icns` icon generation, and ad-hoc `codesign`.
- `README.md` — Build, bundle, install, and `defaults write` override documentation.
- `Tests/TokenUsageCoreTests/` — Swift Testing suites covering Tasks 1–5.

---

### Task 1: SwiftPM Package Setup, Core Models & Formatters

**Files:**
- Create: `Package.swift`
- Create: `Sources/TokenUsageCore/Models/UsageModels.swift`
- Create: `Sources/TokenUsageCore/Formatting/UsageFormatters.swift`
- Create: `Sources/TokenUsage/App/TokenUsageApp.swift` (minimal placeholder `main` so `swift build` compiles all targets)
- Test: `Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift`

**Interfaces:**
- Produces:
  - `public enum ProviderID: String, CaseIterable, Sendable, Hashable` (`.gemini`, `.codex`) with `shortCode: String` (`"G"`, `"C"`), `defaultDisplayName: String` (`"Gemini Models"`, `"Codex"`).
  - `public enum QuotaWindowKind: String, Sendable, Hashable` (`.fiveHour`, `.weekly`) with `displayTitle: String` (`"5h limit"`, `"Weekly limit"`).
  - `public enum QuotaHealth: Sendable, Equatable` (`.healthy`, `.warning`, `.critical`, `.unavailable`) with `static func from(remainingPercent: Int?) -> QuotaHealth` (`> 50` healthy, `21...50` warning, `<= 20` critical, `nil` unavailable).
  - `public struct QuotaWindow: Sendable, Equatable, Identifiable` (`id`, `kind: QuotaWindowKind`, `remainingPercent: Int`, `resetsAt: Date?`).
  - `public struct DailyTokenPoint: Sendable, Equatable, Identifiable` (`id`, `dayStart: Date`, `totalTokens: Int64`, `inputTokens: Int64`, `cachedInputTokens: Int64`, `outputTokens: Int64`, `reasoningTokens: Int64`).
  - `public struct ModelTokenBreakdown: Sendable, Equatable, Identifiable` (`id`, `modelName: String`, `todayTokens: Int64`, `sevenDayTokens: Int64`, `cachedInputTokens: Int64`, `reasoningTokens: Int64`).
  - `public struct ProfileTokenBreakdown: Sendable, Equatable, Identifiable` (`id`, `profileName: String`, `todayTokens: Int64`, `sevenDayTokens: Int64`).
  - `public struct TokenUsageSummary: Sendable, Equatable` (`todayTokens: Int64`, `sevenDayTokens: Int64`, `dailySeries: [DailyTokenPoint]`, `byModel: [ModelTokenBreakdown]`, `byProfile: [ProfileTokenBreakdown]`, `static let empty: TokenUsageSummary`).
  - `public struct ProviderSnapshot: Sendable, Equatable, Identifiable` (`id: ProviderID`, `displayName: String`, `planLabel: String?`, `windows: [QuotaWindow]`, `tokens: TokenUsageSummary`, `fetchedAt: Date`, `isStale: Bool`, `errorMessage: String?`, computed `lowestRemainingPercent: Int?`, `health: QuotaHealth`).
  - `public enum RefreshInterval: Int, CaseIterable, Sendable` (`.oneMinute = 60`, `.twoMinutes = 120`, `.fiveMinutes = 300`, `.paused = 0`) with `displayLabel: String` (`"1m"`, `"2m"`, `"5m"`, `"Paused"`).
  - `public protocol UsageProvider: Sendable { var id: ProviderID { get }; func fetch(now: Date) async -> Result<ProviderSnapshot, Error> }`.
  - `public enum UsageFormatters`: `formatTokenCount(_ count: Int64) -> String`, `formatResetCountdown(until resetsAt: Date?, now: Date) -> String`, `formatRelativeUpdated(from fetchedAt: Date?, now: Date) -> String`, `menuBarSegment(providerID: ProviderID, snapshot: ProviderSnapshot?) -> (text: String, health: QuotaHealth)`.

- [ ] **Step 1: Scaffold `Package.swift` and placeholder targets**

Create `Package.swift` (`swift-tools-version: 6.0`, `platforms: [.macOS(.v14)]`, targets `TokenUsageCore` linking `sqlite3`, executable `TokenUsage`, test target `TokenUsageCoreTests`) and minimal placeholder files so `swift test` can compile the test target.

- [ ] **Step 2: Write failing tests in `Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift`**

```swift
import Foundation
import Testing
@testable import TokenUsageCore

@Test func quotaHealthThresholdsMatchSpec() {
    #expect(QuotaHealth.from(remainingPercent: 51) == .healthy)
    #expect(QuotaHealth.from(remainingPercent: 50) == .warning)
    #expect(QuotaHealth.from(remainingPercent: 21) == .warning)
    #expect(QuotaHealth.from(remainingPercent: 20) == .critical)
    #expect(QuotaHealth.from(remainingPercent: 0) == .critical)
    #expect(QuotaHealth.from(remainingPercent: nil) == .unavailable)
}

@Test func snapshotLowestRemainingPercentPicksTightestWindow() {
    let snap = ProviderSnapshot(
        id: .gemini,
        displayName: "Gemini Models",
        planLabel: nil,
        windows: [
            QuotaWindow(kind: .weekly, remainingPercent: 83, resetsAt: nil),
            QuotaWindow(kind: .fiveHour, remainingPercent: 48, resetsAt: nil)
        ],
        tokens: .empty,
        fetchedAt: Date(),
        isStale: false,
        errorMessage: nil
    )
    #expect(snap.lowestRemainingPercent == 48)
    #expect(snap.health == .warning)
}

@Test func tokenCountFormattingCoversRanges() {
    #expect(UsageFormatters.formatTokenCount(0) == "0")
    #expect(UsageFormatters.formatTokenCount(950) == "950")
    #expect(UsageFormatters.formatTokenCount(1_250) == "1.3K")
    #expect(UsageFormatters.formatTokenCount(640_000) == "640K")
    #expect(UsageFormatters.formatTokenCount(1_840_000) == "1.8M")
    #expect(UsageFormatters.formatTokenCount(1_250_000_000) == "1.3B")
}

@Test func resetCountdownHandlesDaysHoursMinutesAndEpochZero() {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    #expect(UsageFormatters.formatResetCountdown(until: nil, now: now) == "Ready")
    #expect(UsageFormatters.formatResetCountdown(until: Date(timeIntervalSince1970: 0), now: now) == "Ready")
    #expect(UsageFormatters.formatResetCountdown(until: now.addingTimeInterval(-60), now: now) == "Ready")
    #expect(UsageFormatters.formatResetCountdown(until: now.addingTimeInterval(45), now: now) == "Resets in <1m")
    #expect(UsageFormatters.formatResetCountdown(until: now.addingTimeInterval(3 * 3600 + 11 * 60), now: now) == "Resets in 3h 11m")
    #expect(UsageFormatters.formatResetCountdown(until: now.addingTimeInterval(6 * 86400 + 17 * 3600), now: now) == "Resets in 6d 17h")
}

@Test func menuBarSegmentHandlesAvailableAndUnavailable() {
    let missing = UsageFormatters.menuBarSegment(providerID: .gemini, snapshot: nil)
    #expect(missing.text == "G --")
    #expect(missing.health == .unavailable)
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `swift test --filter UsageModelsAndFormattersTests`
Expected: FAIL (missing types/methods).

- [ ] **Step 4: Implement `UsageModels.swift` and `UsageFormatters.swift`**

Implement all types and formatters matching the Interfaces block above. In `formatResetCountdown(until:now:)`, treat `nil`, `resetsAt.timeIntervalSince1970 <= 1`, or `resetsAt <= now` as `"Ready"`; `< 60s` as `"Resets in <1m"`; `>= 1 day` as `"Resets in \(days)d \(hours)h"`; otherwise `"Resets in \(hours)h \(mins)m"` (or `"Resets in \(mins)m"` when `hours == 0`).

- [ ] **Step 5: Run tests to verify they pass**

Run: `swift test --filter UsageModelsAndFormattersTests`
Expected: PASS (all 5 tests green).

- [ ] **Step 6: Commit**

```bash
git add Package.swift Sources/TokenUsageCore/Models/UsageModels.swift Sources/TokenUsageCore/Formatting/UsageFormatters.swift Sources/TokenUsage/App/TokenUsageApp.swift Tests/TokenUsageCoreTests/UsageModelsAndFormattersTests.swift
git commit -m "feat: scaffold SwiftPM package with core usage models and formatters"
```

---

### Task 2: Binary Discovery & Async Subprocess Runner

**Files:**
- Create: `Sources/TokenUsageCore/Support/BinaryResolver.swift`
- Create: `Sources/TokenUsageCore/Support/ProcessRunner.swift`
- Test: `Tests/TokenUsageCoreTests/BinaryResolverAndProcessRunnerTests.swift`

**Interfaces:**
- Consumes: Foundation only.
- Produces:
  - `public struct BinaryResolver: Sendable` with `public static let agyOverrideKey = "agyBinaryPath"`, `public static let codexOverrideKey = "codexBinaryPath"`, `init(searchDirectories: [String], environmentPath: String?, fileExists: @escaping @Sendable (String) -> Bool)` and `public static let live: BinaryResolver`, plus `public func resolve(binaryName: String, overridePath: String?) -> String?`.
  - `public struct ProcessResult: Sendable, Equatable` (`exitCode: Int32`, `stdout: Data`, `stderr: Data`).
  - `public enum ProcessRunnerError: Error, Sendable, Equatable` (`.launchFailed(String)`, `.timedOut(seconds: Double)`, `.nonZeroExit(code: Int32, stderr: String)`).
  - `public protocol ProcessRunner: Sendable { func run(executablePath: String, arguments: [String], stdinData: Data?, timeoutSeconds: Double, stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?) async throws -> ProcessResult }`.
  - `public struct SubprocessRunner: ProcessRunner` (uses `Foundation.Process`, pipes stdin/stdout/stderr off the main thread, cancels/terminates process cleanly on timeout or early line match so `codex app-server` never lingers).

- [ ] **Step 1: Write failing tests in `Tests/TokenUsageCoreTests/BinaryResolverAndProcessRunnerTests.swift`**

```swift
import Foundation
import Testing
@testable import TokenUsageCore

@Test func binaryResolverPrefersOverrideThenStandardDirsThenPath() {
    let existing: Set<String> = ["/custom/agy", "/opt/homebrew/bin/codex", "/extra/bin/tool"]
    let resolver = BinaryResolver(
        searchDirectories: ["/Users/test/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"],
        environmentPath: "/usr/bin:/extra/bin",
        fileExists: { existing.contains($0) }
    )
    #expect(resolver.resolve(binaryName: "agy", overridePath: "/custom/agy") == "/custom/agy")
    #expect(resolver.resolve(binaryName: "codex", overridePath: nil) == "/opt/homebrew/bin/codex")
    #expect(resolver.resolve(binaryName: "tool", overridePath: nil) == "/extra/bin/tool")
    #expect(resolver.resolve(binaryName: "missing", overridePath: "/nope") == nil)
}

@Test func subprocessRunnerCapturesStdoutAndStdin() async throws {
    let runner = SubprocessRunner()
    let result = try await runner.run(
        executablePath: "/bin/cat",
        arguments: [],
        stdinData: Data("hello\n".utf8),
        timeoutSeconds: 5,
        stopAfterReadingLineMatching: nil
    )
    #expect(result.exitCode == 0)
    #expect(String(data: result.stdout, encoding: .utf8) == "hello\n")
}

@Test func subprocessRunnerTerminatesOnTimeout() async {
    let runner = SubprocessRunner()
    do {
        _ = try await runner.run(
            executablePath: "/bin/sleep",
            arguments: ["10"],
            stdinData: nil,
            timeoutSeconds: 0.3,
            stopAfterReadingLineMatching: nil
        )
        Issue.record("Expected timeout error")
    } catch let error as ProcessRunnerError {
        #expect(error == .timedOut(seconds: 0.3))
    } catch {
        Issue.record("Unexpected error: \(error)")
    }
}

@Test func subprocessRunnerStopsEarlyOnMatchingLineAndTerminatesProcess() async throws {
    let runner = SubprocessRunner()
    let result = try await runner.run(
        executablePath: "/bin/sh",
        arguments: ["-c", "echo '{\"id\":1}'; echo '{\"id\":2}'; sleep 10"],
        stdinData: nil,
        timeoutSeconds: 5,
        stopAfterReadingLineMatching: { $0.contains("\"id\":2") }
    )
    let text = String(data: result.stdout, encoding: .utf8) ?? ""
    #expect(text.contains("\"id\":2"))
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter BinaryResolverAndProcessRunnerTests`
Expected: FAIL.

- [ ] **Step 3: Implement `BinaryResolver.swift` and `ProcessRunner.swift`**

In `BinaryResolver.live`, search `["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]`, expand tilde on `overridePath`, check `FileManager.default.isExecutableFile(atPath:)`, and fall back to `ProcessInfo.processInfo.environment["PATH"]`.
In `SubprocessRunner`, read stdout incrementally when `stopAfterReadingLineMatching` is provided (closing stdin if `stdinData` is given and not keeping an interactive server alive beyond matching the target line), enforce a `DispatchSourceTimer` / `Task` timeout that calls `process.terminate()`, and avoid Swift 6 Sendable races via a lock/actor guard around continuation resumption.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter BinaryResolverAndProcessRunnerTests`
Expected: PASS (all 4 tests complete in < 2s with no lingering `sleep` processes).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Support/BinaryResolver.swift Sources/TokenUsageCore/Support/ProcessRunner.swift Tests/TokenUsageCoreTests/BinaryResolverAndProcessRunnerTests.swift
git commit -m "feat: add binary resolver and timeout-bounded async subprocess runner"
```

---

### Task 3: Gemini / Antigravity Collector (Quota Parser + T3 SQLite Reader + Provider)

**Files:**
- Create: `Sources/TokenUsageCore/Providers/GeminiUsageParser.swift`
- Create: `Sources/TokenUsageCore/Providers/T3SQLiteReader.swift`
- Create: `Sources/TokenUsageCore/Providers/GeminiProvider.swift`
- Test: `Tests/TokenUsageCoreTests/GeminiProviderTests.swift`

**Interfaces:**
- Consumes: Task 1 (`UsageModels`, `UsageProvider`), Task 2 (`BinaryResolver`, `ProcessRunner`).
- Produces:
  - `public enum GeminiUsageParser { public static func parseQuotaWindows(from jsonData: Data) throws -> [QuotaWindow] }`
  - `public struct T3SQLiteReader: Sendable { public init(databasePath: String); public func readAntigravityUsage(now: Date, calendar: Calendar = .current) throws -> TokenUsageSummary }`
  - `public struct GeminiProvider: UsageProvider { public init(binaryPathProvider: @escaping @Sendable () -> String?, runner: any ProcessRunner, sqliteReader: T3SQLiteReader) }`

- [ ] **Step 1: Write failing tests in `Tests/TokenUsageCoreTests/GeminiProviderTests.swift`**

```swift
import Foundation
import SQLite3
import Testing
@testable import TokenUsageCore

@Test func geminiParserExtractsGeminiModelsGroupOnly() throws {
    let fixture = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.8275,"reset_time":"2026-12-08T10:18:19Z"},
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.4845,"reset_time":"2026-12-01T20:18:19Z"}
      ]},
      {"name":"Claude and GPT models","buckets":[
        {"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}
      ]}
    ]}}}
    """
    let windows = try GeminiUsageParser.parseQuotaWindows(from: Data(fixture.utf8))
    #expect(windows.count == 2)
    #expect(windows.first(where: { $0.kind == .weekly })?.remainingPercent == 83)
    #expect(windows.first(where: { $0.kind == .fiveHour })?.remainingPercent == 48)
}

@Test func geminiParserRejectsNonSuccessStatus() {
    let fixture = #"{"status":"ERROR","response":"Not authenticated"}"#
    #expect(throws: Error.self) {
        _ = try GeminiUsageParser.parseQuotaWindows(from: Data(fixture.utf8))
    }
}

@Test func t3SQLiteReaderAggregatesProfilesModelsAndNullFallbacks() throws {
    // Creates a temp SQLite DB with orchestration_v2_projection_provider_threads,
    // orchestration_v2_projection_provider_turns, and orchestration_v2_projection_runs:
    // - Row 1 (today, antigravity): models=["gemini-4-neon"], input=1000, cached=800, output=200, reasoning=50
    // - Row 2 (today, antigravity_2): models=null -> falls back to runs.modelSelection.model="gemini-4-hydrogen", input=500, output=100
    // - Row 3 (2 days ago, antigravity): turnTokenUsage=null -> skipped safely
    // - Row 4 (2 days ago, codex): ignored (provider does not match antigravity%)
    // Verifies: todayTokens == 1800, sevenDayTokens == 1800, dailySeries.count == 7,
    // byModel contains gemini-4-neon (1200) and gemini-4-hydrogen (600),
    // byProfile contains antigravity (1200) and antigravity_2 (600).
}

@Test func t3SQLiteReaderReturnsEmptyWhenDatabaseMissing() throws {
    let reader = T3SQLiteReader(databasePath: "/tmp/nonexistent-t3-state-\(UUID().uuidString).sqlite")
    let summary = try reader.readAntigravityUsage(now: Date())
    #expect(summary.todayTokens == 0)
    #expect(summary.sevenDayTokens == 0)
    #expect(summary.dailySeries.count == 7)
}

@Test func geminiProviderCombinesQuotaAndTokens() async throws {
    // Uses mock ProcessRunner returning valid agy JSON + temp SQLite DB.
    // Asserts Result.success with displayName == "Gemini Models", 2 windows, and expected token totals.
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter GeminiProviderTests`
Expected: FAIL.

- [ ] **Step 3: Implement `GeminiUsageParser.swift`, `T3SQLiteReader.swift`, and `GeminiProvider.swift`**

- `GeminiUsageParser`: decode single JSON object, verify `status == "SUCCESS"`, select group `name == "Gemini Models"`, map buckets by `window` (`"weekly"` -> `.weekly`, `"5h"` -> `.fiveHour`), clamp `Int((remaining_fraction * 100).rounded())` to `0...100`, parse ISO-8601 `reset_time` (converting epoch `<= 1` to `nil`), sort `[.weekly, .fiveHour]`.
- `T3SQLiteReader`: if file does not exist return a zero-filled 7-day `TokenUsageSummary`; otherwise open with `sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)` and `sqlite3_busy_timeout(db, 2000)`. Query `orchestration_v2_projection_provider_turns t` joined with `orchestration_v2_projection_provider_threads pt` and left-joined with per-thread `orchestration_v2_projection_runs` model fallback (`COALESCE(json_extract(t.payload_json, '$.turnTokenUsage.models[0]'), r.model, 'unknown')`), filtering `pt.provider LIKE 'antigravity%' AND t.status = 'completed' AND t.completed_at >= ?`. Compute `total = input + output`, bucket into the 7 local calendar days ending on `calendar.startOfDay(for: now)`, and aggregate `byModel` and `byProfile` sorted descending by `sevenDayTokens`.
- `GeminiProvider`: invoke `<agy_bin> --print /usage --output-format json` (`timeoutSeconds: 15`) and read SQLite concurrently; if `agy` fails return `.failure` (letting `UsageStore` preserve stale quota), while if SQLite fails keep quota and attach empty tokens.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter GeminiProviderTests`
Expected: PASS (all 5 tests green).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Providers/GeminiUsageParser.swift Sources/TokenUsageCore/Providers/T3SQLiteReader.swift Sources/TokenUsageCore/Providers/GeminiProvider.swift Tests/TokenUsageCoreTests/GeminiProviderTests.swift
git commit -m "feat: add Gemini quota parser, T3 SQLite reader, and Gemini provider"
```

---

### Task 4: Codex Collector (Quota Parser + Streaming JSONL Scanner + Provider)

**Files:**
- Create: `Sources/TokenUsageCore/Providers/CodexQuotaParser.swift`
- Create: `Sources/TokenUsageCore/Providers/CodexSessionScanner.swift`
- Create: `Sources/TokenUsageCore/Providers/CodexProvider.swift`
- Test: `Tests/TokenUsageCoreTests/CodexProviderTests.swift`

**Interfaces:**
- Consumes: Task 1 (`UsageModels`, `UsageProvider`), Task 2 (`BinaryResolver`, `ProcessRunner`).
- Produces:
  - `public struct CodexQuotaResult: Sendable, Equatable` (`planLabel: String?`, `windows: [QuotaWindow]`).
  - `public enum CodexQuotaParser { public static func parseAppServerStdout(_ data: Data) throws -> CodexQuotaResult; public static func parseFallbackRateLimitsJSON(_ object: [String: Any]) -> CodexQuotaResult? }`
  - `public struct CodexScanOutput: Sendable, Equatable` (`summary: TokenUsageSummary`, `latestFallbackQuota: CodexQuotaResult?`).
  - `public actor CodexSessionScanner { public init(sessionsRootPath: String); public func scan(now: Date, calendar: Calendar = .current) -> CodexScanOutput }`
  - `public struct CodexProvider: UsageProvider { public init(binaryPathProvider: @escaping @Sendable () -> String?, runner: any ProcessRunner, scanner: CodexSessionScanner) }`

- [ ] **Step 1: Write failing tests in `Tests/TokenUsageCoreTests/CodexProviderTests.swift`**

```swift
import Foundation
import Testing
@testable import TokenUsageCore

@Test func codexParserHandlesInterleavedNotificationsAndWindowDurationMapping() throws {
    let stdout = """
    {"id":1,"result":{"userAgent":"token-usage/1.0"}}
    {"method":"remoteControl/status/changed","params":{"status":"disabled"}}
    {"id":2,"result":{"rateLimits":{"planType":"plus","primary":{"usedPercent":10,"windowDurationMins":10080,"resetsAt":1796627190},"secondary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1796157894}}}}
    """
    let parsed = try CodexQuotaParser.parseAppServerStdout(Data(stdout.utf8))
    #expect(parsed.planLabel == "Plus")
    #expect(parsed.windows.first(where: { $0.kind == .weekly })?.remainingPercent == 90)
    #expect(parsed.windows.first(where: { $0.kind == .fiveHour })?.remainingPercent == 75)
}

@Test func codexScannerDeduplicatesTotalsHandlesResetNullInfoAndTruncatedLine() async throws {
    // Creates temp ~/.codex/sessions/2026/12/01/rollout-test.jsonl containing:
    // 1. turn_context with model "gpt-6.2-sol"
    // 2. token_count with info: null (skipped safely)
    // 3. token_count with total_token_usage {input: 1000, output: 100, total: 1100}, last_token_usage {input: 1000, output: 100}, rate_limits (snake_case: used_percent 3.0 / 9.0, plan_type "plus")
    // 4. Duplicate token_count with identical total_token_usage {total: 1100} -> adds 0
    // 5. Next token_count with total_token_usage {input: 1500, output: 150, total: 1650} -> adds +550
    // 6. Counter reset token_count with total_token_usage {input: 200, output: 50, total: 250}, last_token_usage {input: 200, output: 50} -> adds +250
    // 7. Malformed truncated trailing JSON line '{"type":"event_msg"' -> skipped safely
    // Also places an uncompressed .jsonl.zst sibling file to verify .zst is skipped.
    // Asserts todayTokens == 1900, sevenDayTokens == 1900, byModel["gpt-6.2-sol"] == 1900,
    // and latestFallbackQuota?.windows has 5h == 97% and weekly == 91%, planLabel == "Plus".
}

@Test func codexScannerUsesCacheWhenFileUnchangedAndInvalidatesOnModification() async throws {
    // Scans once, confirms totals; appends a new token_count line changing file size,
    // scans again and asserts totals reflect the newly appended tokens.
}

@Test func codexProviderFallsBackToCachedJSONLRateLimitsWhenAppServerTimesOut() async throws {
    // Uses mock ProcessRunner that throws ProcessRunnerError.timedOut(seconds: 15)
    // paired with a CodexSessionScanner whose fixture includes snake_case rate_limits.
    // Asserts Result.success with isStale == true, windows populated from JSONL fallback,
    // and errorMessage describing the live-poll fallback.
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter CodexProviderTests`
Expected: FAIL.

- [ ] **Step 3: Implement `CodexQuotaParser.swift`, `CodexSessionScanner.swift`, and `CodexProvider.swift`**

- `CodexQuotaParser`: scan newline-delimited JSON from `app-server` stdout for the line with `id == 2`, map `primary`/`secondary` by `windowDurationMins` (`<= 360` -> `.fiveHour`, `>= 1440` -> `.weekly`), compute `remaining = max(0, min(100, Int((100.0 - usedPercent).rounded())))`, capitalize `planType` (e.g., `"plus"` -> `"Plus"`). `parseFallbackRateLimitsJSON` parses the snake_case keys (`plan_type`, `used_percent`, `window_minutes`, `resets_at`).
- `CodexSessionScanner`: enumerate `sessionsRootPath` for regular `.jsonl` files (skip `.jsonl.zst`) with `contentModificationDate >= now - 8 days`. Maintain an in-memory cache `[String: CachedFileSummary]` keyed by `(mtime, fileSize)`. Stream files line-by-line (e.g., `FileHandle` buffered chunk reader or `URL.lines` so 15 MB files don't spike memory), tracking `currentModel` from `turn_context`, computing cumulative `total_token_usage` deltas (with fallback to `last_token_usage` on first event or counter drop), skipping malformed lines and `payload.info == null`, and keeping the newest `payload.rate_limits` seen by timestamp.
- `CodexProvider`: send the two JSON-RPC lines (`initialize` + `account/rateLimits/read`) to `<codex_bin> -s read-only -a never app-server` with `stopAfterReadingLineMatching: { $0.contains("\"id\":2") || $0.contains("\"id\": 2") }` and `timeoutSeconds: 15`, while scanning sessions concurrently. On live-poll failure, if `scanner` found `latestFallbackQuota`, return `.success` with `isStale: true` and `errorMessage`; otherwise return `.failure`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter CodexProviderTests`
Expected: PASS (all 4 tests green).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Providers/CodexQuotaParser.swift Sources/TokenUsageCore/Providers/CodexSessionScanner.swift Sources/TokenUsageCore/Providers/CodexProvider.swift Tests/TokenUsageCoreTests/CodexProviderTests.swift
git commit -m "feat: add Codex app-server parser, cached JSONL scanner, and Codex provider"
```

---

### Task 5: Reactive UsageStore, Persistence, Parallel Polling & Stale Preservation

**Files:**
- Create: `Sources/TokenUsageCore/Store/UsageStore.swift`
- Test: `Tests/TokenUsageCoreTests/UsageStoreTests.swift`

**Interfaces:**
- Consumes: Task 1 (`UsageModels`, `UsageProvider`, `RefreshInterval`).
- Produces:
  - `@MainActor public final class UsageStore: ObservableObject`
    - Published state: `snapshots: [ProviderID: ProviderSnapshot]`, `isRefreshing: Bool`, `lastUpdatedAt: Date?`, `countdownNow: Date`, `showCharts: Bool` (default `false`, persisted under `"showCharts"`), `refreshInterval: RefreshInterval` (default `.twoMinutes`, persisted under `"refreshIntervalSeconds"`), `expandedProviders: Set<ProviderID>`.
    - `public init(providers: [any UsageProvider], userDefaults: UserDefaults = .standard, nowProvider: @escaping @Sendable () -> Date = { Date() })`
    - `public func refreshAll() async` (runs all providers concurrently via `withTaskGroup`, coalesces overlapping refreshes, preserves prior snapshot marked `isStale = true` + `errorMessage` on failure, records error snapshot when no prior snapshot exists).
    - `public func refreshIfStale(thresholdSeconds: TimeInterval = 30) async`
    - `public func startTimers()` / `public func stopTimers()` (auto-refresh timer respecting `refreshInterval`, plus 30-second `countdownNow` tick).
    - `public func toggleExpanded(_ id: ProviderID)`

- [ ] **Step 1: Write failing tests in `Tests/TokenUsageCoreTests/UsageStoreTests.swift`**

```swift
import Foundation
import Testing
@testable import TokenUsageCore

@MainActor
@Test func storeDefaultsShowChartsFalseAndPersistsSettings() {
    let suite = "TokenUsageStoreTest-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let store = UsageStore(providers: [], userDefaults: defaults)
    #expect(store.showCharts == false)
    #expect(store.refreshInterval == .twoMinutes)

    store.showCharts = true
    store.refreshInterval = .fiveMinutes

    let reloaded = UsageStore(providers: [], userDefaults: defaults)
    #expect(reloaded.showCharts == true)
    #expect(reloaded.refreshInterval == .fiveMinutes)
}

@MainActor
@Test func storeIsolatesProviderFailuresAndPreservesStaleSnapshot() async {
    // Provider A (gemini) succeeds on call 1 (48% left), then fails on call 2.
    // Provider B (codex) succeeds on both calls (100%, then 95%).
    // After call 1: gemini.isStale == false, lowest == 48; codex.lowest == 100.
    // After call 2: gemini retains lowest == 48 with isStale == true and non-nil errorMessage;
    // codex updates cleanly to lowest == 95 with isStale == false.
}

@MainActor
@Test func storeRefreshIfStaleSkipsRecentAndRefreshesExpired() async {
    // Verifies refreshIfStale(thresholdSeconds: 30) skips when lastUpdatedAt is 10s ago
    // and triggers a refresh when 35s have elapsed.
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter UsageStoreTests`
Expected: FAIL.

- [ ] **Step 3: Implement `UsageStore.swift`**

Run providers concurrently with `withTaskGroup`, updating `snapshots` per provider independently. Persist `showCharts` and `refreshInterval` in `userDefaults` via `didSet` (re-arming the refresh timer when `refreshInterval` changes). Use Swift `Task`-based timers (or `Timer.scheduledTimer`) cleanly cancelled in `stopTimers()`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter UsageStoreTests`
Expected: PASS (all 3 tests green).

- [ ] **Step 5: Commit**

```bash
git add Sources/TokenUsageCore/Store/UsageStore.swift Tests/TokenUsageCoreTests/UsageStoreTests.swift
git commit -m "feat: add UsageStore with parallel polling, persistence, and stale handling"
```

---

### Task 6: Native macOS Menu Bar Shell & SwiftUI Popover UI

**Files:**
- Create: `Sources/TokenUsage/Views/QuotaComponents.swift`
- Create: `Sources/TokenUsage/Views/ProviderSectionView.swift`
- Create: `Sources/TokenUsage/Views/PopoverRootView.swift`
- Modify: `Sources/TokenUsage/App/TokenUsageApp.swift`

**Interfaces:**
- Consumes: Tasks 1–5 (`UsageStore`, `UsageModels`, `UsageFormatters`, `BinaryResolver`, `SubprocessRunner`, `GeminiProvider`, `T3SQLiteReader`, `CodexProvider`, `CodexSessionScanner`).
- Produces: Complete macOS menu bar application (`TokenUsage` executable target).

- [ ] **Step 1: Implement `QuotaComponents.swift`**

Create:
- `CircularProgressRingView(remainingPercent: Int, tint: Color)` — 20x20pt circular stroke ring (`lineWidth: 2.6`, `-90°` rotation, background track, rounded cap).
- `TokenSparklineView(points: [DailyTokenPoint], accentColor: Color)` — Swift `Charts` smooth `AreaMark` + `LineMark` (`interpolationMethod(.catmullRom)`), ~48pt tall, hidden axes, header showing `"7-day tokens"` and `"peak \(formatted)/d"`.
- `QuotaHealth.swiftUIColor(providerDefault:)` and `QuotaHealth.statusBarNSColor` (`healthy` -> standard/accent, `warning` -> `.systemOrange`, `critical` -> `.systemRed`, `unavailable` -> `.secondaryLabelColor`).

- [ ] **Step 2: Implement `ProviderSectionView.swift`**

Render one provider block:
- Clickable header: 7pt colored status dot (Gemini green / Codex accent blue) + provider title + optional plan badge (e.g., `Codex (Plus)`) + stale warning icon with `errorMessage` tooltip when `isStale` + disclosure chevron toggling `store.toggleExpanded(providerID)`.
- Quota rows (Weekly first, then 5h): label (`Weekly limit` / `5h limit`) + secondary live reset text from `UsageFormatters.formatResetCountdown(until:now:store.countdownNow)` on left; monospaced `"\(window.remainingPercent)% left"` + `CircularProgressRingView` on right. If `windows.isEmpty`, show a compact unavailable/error line.
- Minimal token summary bar (always visible): `"Daily: \(today) tok"` on left, `"Weekly: \(sevenDay) tok"` on right in subtle secondary pill (`monospacedDigit`).
- Conditional `TokenSparklineView` rendered only when `store.showCharts == true`.
- Collapsible breakdown (when `store.expandedProviders.contains(providerID)`): per-model rows (`modelName`, `Today`, `7d`) and, when `byProfile.count > 1`, per-profile rows (`antigravity`, `antigravity_2`).

- [ ] **Step 3: Implement `PopoverRootView.swift`**

Render popover (~330 pt wide, native translucent surface):
- Header: `Token Usage` + subtitle (`"Refreshing…"` or `UsageFormatters.formatRelativeUpdated(from:store.lastUpdatedAt, now:store.countdownNow)`) on left; manual Refresh (`↻`) button (`arrow.clockwise`, `.keyboardShortcut("r", modifiers: .command)`) and `Menu` (`⋯`, `ellipsis`) button on right.
- `⋯` menu items:
  - Toggle `"Show 7-Day Charts"` (`$store.showCharts`)
  - Submenu `"Refresh Interval"` (`1 min`, `2 min`, `5 min`, `Paused`)
  - Toggle `"Launch at Login"` (wired to `LaunchAtLoginController`, disabled with note when not running from a `.app` bundle)
  - Divider
  - `"Refresh Now"`
  - `"Quit Token Usage"`
- Stacked `ProviderSectionView`s for `[.gemini, .codex]` separated by subtle `Divider()`s.
- Footer: left status (`"Auto-refresh · \(store.refreshInterval.displayLabel)"` or `"Paused"`), right `"Quit"` button.

- [ ] **Step 4: Implement `TokenUsageApp.swift`**

Create AppKit `@main` entry point and `AppDelegate`:
- Sets `NSApp.setActivationPolicy(.accessory)`.
- Instantiates live `GeminiProvider` (using `BinaryResolver.live` + `UserDefaults` `agyBinaryPath`, `~/.t3/userdata/statev2.sqlite`), live `CodexProvider` (using `BinaryResolver.live` + `UserDefaults` `codexBinaryPath`, `~/.codex/sessions`), and `UsageStore`.
- Creates `NSStatusItem` (`NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)`) and observes `store.$snapshots` via Combine to update `button.attributedTitle` with tabular monospaced attributed text (`G 48% · C 100%`) tinted per segment by `QuotaHealth.statusBarNSColor`.
- Creates `NSPopover` (`behavior = .transient`, `animates = true`) hosting `PopoverRootView`; clicking the status item toggles it and triggers `store.refreshIfStale(thresholdSeconds: 30)`.
- Registers `NSWorkspace.shared.notificationCenter` observer for `NSWorkspace.didWakeNotification` to trigger `store.refreshAll()`.
- Includes `LaunchAtLoginController` wrapping `SMAppService.mainApp` (only active when `Bundle.main.bundleURL.pathExtension == "app"`).
- Starts timers and triggers initial `store.refreshAll()` on `applicationDidFinishLaunching`.

- [ ] **Step 5: Build and run full test suite**

Run: `swift build && swift test`
Expected: Build succeeds with 0 errors and all tests in `TokenUsageCoreTests` pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/TokenUsage/
git commit -m "feat: implement native macOS menu bar status item and SwiftUI popover UI"
```

---

### Task 7: App Bundle Packaging Script, Live Smoke Verification & README

**Files:**
- Create: `scripts/bundle.sh`
- Create: `.gitignore`
- Modify: `README.md`

**Interfaces:**
- Consumes: Task 6 (`TokenUsage` release executable), existing `assets/icon.svg`.
- Produces: Reproducible `build/TokenUsage.app` bundle + user documentation.

- [ ] **Step 1: Create `scripts/bundle.sh`**

Executable shell script (`chmod +x scripts/bundle.sh`) that:
1. Runs `swift build -c release`.
2. Creates `build/TokenUsage.app/Contents/{MacOS,Resources}`.
3. Copies `.build/release/TokenUsage` into `Contents/MacOS/TokenUsage`.
4. Writes `Contents/Info.plist` with `CFBundleIdentifier = com.tokenusage.app`, `CFBundleName = Token Usage`, `CFBundleExecutable = TokenUsage`, `CFBundleShortVersionString = 1.0.0`, `LSMinimumSystemVersion = 14.0`, `LSUIElement = true`, and `CFBundleIconFile = AppIcon`.
5. Renders `assets/icon.svg` to PNG via `qlmanage -t -s 1024 -o <tmp>` (if available) and builds `Contents/Resources/AppIcon.icns` via `sips` + `iconutil` (skipping cleanly without failing if SVG thumbnailing isn't available).
6. Runs `codesign --force --deep --sign - build/TokenUsage.app`.
7. Prints the built app path and copy-to-`/Applications` command.

- [ ] **Step 2: Update `README.md`**

Document:
- What the app shows (compact menu bar %, minimal popover default, toggleable 7-day charts, expandable model breakdown, zero-token local data sources).
- How to run tests (`swift test`), build & package (`./scripts/bundle.sh`), launch (`open build/TokenUsage.app`), and install to `/Applications`.
- Headless binary override keys (`defaults write com.tokenusage.app agyBinaryPath /path/to/agy` and `codexBinaryPath`).

- [ ] **Step 3: Run full verification (tests + bundle + codesign verify)**

Run:
```bash
swift test
./scripts/bundle.sh
codesign --verify --deep --strict build/TokenUsage.app
ls -la build/TokenUsage.app/Contents/MacOS/TokenUsage
```
Expected: All unit tests pass, `build/TokenUsage.app` builds cleanly, `codesign --verify` exits 0.

- [ ] **Step 4: Add `.gitignore` for `.build/` and `build/` and commit**

```bash
git add .gitignore scripts/bundle.sh README.md
git commit -m "chore: add macOS app bundle script, gitignore, and README"
```
