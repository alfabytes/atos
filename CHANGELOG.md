# Changelog

All notable changes to **ATOS (AI Token Usage)** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Open-source repository setup: MIT `LICENSE`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, issue/PR templates, and GitHub Actions CI/Release workflows.
- DMG packaging via `scripts/dmg.sh` (and `scripts/bundle.sh --dmg`) with `--universal` (`arm64` + `x86_64`) support and SHA-256 checksums.

## [1.0.0] - 2026-12-02

### Added
- Native macOS menu bar utility (`TokenUsage.app`) built with AppKit (`NSStatusItem`, `NSPopover`) and SwiftUI.
- Stacked 2-line menu bar indicator showing `5h` and `7d` remaining quota percentages per provider with color-coded health thresholds and official Gemini & OpenAI brand logos.
- Gemini (Antigravity) quota fetching via `agy --print /usage --output-format json` and read-only token aggregation from `~/.t3/userdata/statev2.sqlite`.
- Codex quota fetching via `codex -s read-only -a never app-server` (`account/rateLimits/read`) with fallback to cached `~/.codex/sessions/**/*.jsonl` limits and token aggregation.
- Minimalist popover with 5h/weekly quota rings, live reset countdowns, toggleable 7-day sparkline charts, expandable per-model/per-profile breakdown, auto-refresh intervals (`1m`, `2m`, `5m`, `Paused`), wake-from-sleep refresh, and Launch at Login (`SMAppService`).
- Release packaging script (`scripts/bundle.sh`) generating `Info.plist`, `AppIcon.icns`, and ad-hoc code signing.
