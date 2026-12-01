<img src="assets/icon.svg" width="64" height="64" alt="">

# Token Usage

Lightweight native macOS menu bar utility showing live subscription limits, reset countdowns, and daily/weekly token usage for **Gemini (Antigravity)** and **Codex** used through [T3 Code](https://t3.codes).

## What It Shows

- **Menu bar strip:** Compact remaining percentages per provider (`G 48% · C 100%`) showing the tightest active limit (`min(5h, weekly)`), tinted amber at `≤ 50%` and red at `≤ 20%`.
- **Minimal popover (default):** Circular progress rings for 5-hour and weekly limits, live reset countdowns, and Daily / Weekly token totals.
- **Toggleable 7-day charts:** Turn on **Show 7-Day Charts** in the `⋯` menu to reveal smooth 7-day token sparklines per provider.
- **Per-model breakdown:** Click any provider header to expand Today and 7-day totals by model (and by profile for multi-account Antigravity setups).
- **Zero-token local data:**
  - Gemini live quotas via `agy --print /usage --output-format json`; token totals from `~/.t3/userdata/statev2.sqlite` (read-only).
  - Codex live quotas via `codex -s read-only -a never app-server` (`account/rateLimits/read`), falling back to cached session limits; token totals from `~/.codex/sessions/**/*.jsonl`.

## Requirements

- macOS 14+ (Apple Silicon)
- Swift 6+ via Apple Command Line Tools (no full Xcode required)
- `agy` and/or `codex` CLIs signed in locally

## Build, Test, and Run

Run unit tests (using Swift Testing on Command Line Tools):

```bash
swift test --disable-xctest --enable-swift-testing
```

Build and package `build/TokenUsage.app`:

```bash
./scripts/bundle.sh
open build/TokenUsage.app
```

Install to Applications:

```bash
cp -R build/TokenUsage.app /Applications/TokenUsage.app
```

## Binary Path Overrides

The app automatically searches `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, and `PATH`. To override either CLI path:

```bash
defaults write com.tokenusage.app agyBinaryPath /path/to/agy
defaults write com.tokenusage.app codexBinaryPath /path/to/codex
```

Clear overrides with `defaults delete com.tokenusage.app agyBinaryPath` (or `codexBinaryPath`).
