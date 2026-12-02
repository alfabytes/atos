<p align="left">
  <img src="assets/icon.png" width="80" height="80" alt="ATOS logo">
</p>

# ATOS — AI Token Usage

[![CI](https://github.com/alfabytes/atos/actions/workflows/ci.yml/badge.svg)](https://github.com/alfabytes/atos/actions/workflows/ci.yml)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-orange.svg)](https://swift.org)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue.svg)](https://www.apple.com/macos/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**ATOS** (*AI Token Usage*) is a lightweight, native macOS menu bar utility built with SwiftUI and AppKit that shows live subscription limits, reset countdowns, and daily/weekly token usage for **Gemini (Antigravity)** and **Codex** used through [T3 Code](https://t3.codes).

<p align="center">
  <img src="assets/screenshot.png" width="380" alt="ATOS menu bar and popover preview">
</p>

---

## Features

- **Stacked 2-line menu bar indicator:** Displays both `5h` and `7d` remaining percentages side-by-side per provider alongside the Gemini and OpenAI brand marks, color-coded by health (green `> 50%`, amber `21–50%`, red `≤ 20%`).
- **Compact popover:** Circular progress rings for 5-hour and weekly quota windows, live reset countdowns, and Today / 7-day token totals.
- **Toggleable 7-day charts:** Enable **Show 7-Day Charts** in the `⋯` menu to reveal 7-day token sparklines per provider.
- **Per-model & per-profile breakdown:** Click any provider header to expand Today and 7-day totals by model (and by profile for multi-account Antigravity setups).
- **Zero-token local data sources:**
  - **Gemini (Antigravity):** Live quotas via `agy --print /usage --output-format json`; token totals read directly (read-only) from `~/.t3/userdata/statev2.sqlite`.
  - **Codex:** Live quotas via `codex -s read-only -a never app-server` (`account/rateLimits/read`), falling back to cached session rate limits; token totals scanned from `~/.codex/sessions/**/*.jsonl`.
- **macOS native ergonomics:** Configurable auto-refresh (`1m`, `2m`, `5m`, or `Paused`), automatic refresh on system wake, `⌘R` manual refresh, and **Launch at Login** via `SMAppService`.

---

## Requirements

- **macOS 14.0+** (Sonoma or newer)
- **Swift 6.0+** (via Xcode 16+ or Apple Command Line Tools — no full Xcode required)
- `agy` and/or `codex` CLIs signed in locally

---

## Install

Download the latest Universal macOS `.dmg` (`arm64` + `x86_64`) from [GitHub Releases](https://github.com/alfabytes/atos/releases/latest):

1. Open **`ATOS-1.0.0-universal.dmg`** and drag **`ATOS.app`** into **Applications**.
2. Because this release is ad-hoc signed (not Apple-notarized), macOS Gatekeeper may block first launch. Allow it via either:
   - **System Settings (GUI):** Click **Done** on the alert, open **System Settings → Privacy & Security → Security**, and click **Open Anyway** next to *ATOS*.
   - **Terminal:**
     ```bash
     xattr -cr /Applications/ATOS.app
     ```
3. Open **ATOS.app** from Applications (or Spotlight).

---

## Build from Source

### 1. Clone the repository

```bash
git clone https://github.com/alfabytes/atos.git
cd atos
```

### 2. Run unit tests

```bash
swift test --disable-xctest --enable-swift-testing
```

### 3. Build and run the `.app` bundle

```bash
./scripts/bundle.sh
open build/ATOS.app
```

### 4. Package as a `.dmg` installer (optional)

```bash
# Host architecture (e.g. build/ATOS-1.0.0-arm64.dmg)
./scripts/dmg.sh

# Universal binary (arm64 + x86_64 -> build/ATOS-1.0.0-universal.dmg)
./scripts/dmg.sh --universal
```

> **Note on downloaded `.dmg` builds:** Release `.dmg` builds without an Apple Developer ID signature are ad-hoc signed. If macOS Gatekeeper blocks a downloaded build, allow it via **System Settings → Privacy & Security → Open Anyway** or run `xattr -cr /Applications/ATOS.app` after dragging it to Applications.

### 5. Install to Applications (optional)

```bash
cp -R build/ATOS.app /Applications/ATOS.app
```

---

## Configuration

### Binary path overrides

The app automatically searches `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, and `PATH`. To override either CLI path:

```bash
defaults write com.alfabytes.atos agyBinaryPath /path/to/agy
defaults write com.alfabytes.atos codexBinaryPath /path/to/codex
```

Clear overrides at any time:

```bash
defaults delete com.alfabytes.atos agyBinaryPath
defaults delete com.alfabytes.atos codexBinaryPath
```

---

## Privacy & Security

- Runs **100% locally** on your Mac — no external analytics or telemetry servers are contacted.
- Reads `~/.t3/userdata/statev2.sqlite` in `SQLITE_OPEN_READONLY` mode and scans local `~/.codex/sessions` logs without modifying them.
- See [SECURITY.md](SECURITY.md) to report a vulnerability.

---

## Project Structure

```text
├── Package.swift                 # SwiftPM manifest (macOS 14+, Swift 6)
├── Sources/
│   ├── TokenUsage/               # AppKit status item + SwiftUI popover UI
│   └── TokenUsageCore/           # Providers, parsers, SQLite/JSONL readers, store
├── Tests/
│   └── TokenUsageCoreTests/      # Swift Testing unit test suite
├── scripts/
│   ├── bundle.sh                 # Release build, Info.plist, AppIcon.icns, codesign
│   └── dmg.sh                    # Packages ATOS.app into a compressed .dmg + .sha256
├── assets/
│   ├── icon.png                  # macOS app icon (1024x1024)
│   ├── icon.svg                  # Vector logo
│   └── screenshot.png            # Menu bar & popover preview
└── docs/                         # Architecture specs and implementation plans
```

---

## Contributing

Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) and our [Code of Conduct](CODE_OF_CONDUCT.md) before opening an issue or pull request.

## License

Released under the [MIT License](LICENSE).
