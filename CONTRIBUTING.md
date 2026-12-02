# Contributing to ATOS (AI Token Usage)

Thank you for your interest in contributing to **ATOS**!

## Development Setup

### Prerequisites

- macOS 14.0+ (Sonoma or newer)
- Swift 6.0+ (Xcode 16+ or Apple Command Line Tools)

### Clone & Build

```bash
git clone https://github.com/alfabytes/atos.git
cd atos
swift build
```

### Running Tests

This project uses **Swift Testing** (`import Testing`):

```bash
swift test --disable-xctest --enable-swift-testing
```

### Building the App Bundle & DMG

To build a release `.app` bundle at `build/TokenUsage.app`:

```bash
./scripts/bundle.sh
codesign --verify --deep --strict build/TokenUsage.app
open build/TokenUsage.app
```

To package a distributable `.dmg` (and SHA-256 checksum) in `build/`:

```bash
./scripts/dmg.sh --universal
```

---

## Architecture Guidelines

- **`TokenUsageCore`**: Keep platform-independent models, parsers, CLI runners, and state management (`UsageStore`) isolated here so they remain unit-testable without launching AppKit/SwiftUI.
- **`TokenUsage`**: AppKit status item (`NSStatusItem`, `NSPopover`, `MenuBarStatusRenderer`) and SwiftUI popover views.
- **Concurrency**: Swift 6 strict concurrency is enabled. Prefer `Sendable` types, `actor`s for mutable caches, and `@MainActor` for UI/store state.
- **Zero-dependency ethos**: Avoid adding external Swift packages unless strictly necessary; prefer Apple system frameworks (`AppKit`, `SwiftUI`, `SQLite3`, `Security`, `ServiceManagement`).

---

## Pull Request Process

1. Fork the repository and create a branch from `main` (`git checkout -b feat/my-feature`).
2. Keep changes focused and include unit tests in `Tests/TokenUsageCoreTests/` for core logic or parser changes.
3. Verify all tests and the release bundle build pass locally:
   ```bash
   swift test --disable-xctest --enable-swift-testing
   ./scripts/bundle.sh
   codesign --verify --deep --strict build/TokenUsage.app
   ```
4. Open a pull request describing *what* changed, *why*, and how you verified it (include screenshots for UI changes).

---

## Code of Conduct

Please review and follow [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) in all interactions.
