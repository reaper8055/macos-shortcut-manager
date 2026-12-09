[README](README.md) · **AI Disclosure**

# AI Disclosure & Development Transparency

This document provides complete transparency into which AI tools and models are used to develop **Shortcut Manager for macOS**, how human engineering direction and AI-assisted execution are divided, and how changes are verified before landing in the repository.

## At a Glance

| Area | Details |
| --- | --- |
| **Agentic Development Environment** | Google Antigravity |
| **AI Model Families Used** | Google Gemini models; Anthropic Claude models (Opus & Sonnet) |
| **Human Responsibilities** | Product vision, system architecture, macOS security & privacy constraints, UX design direction, code review, and manual verification on macOS |
| **AI Responsibilities** | Phased Swift/SwiftUI/AppKit implementation, architectural refactors, unit/sanitizer/XCUITest suites, static showcase site (`docs/`), and documentation |
| **Shipped App Runtime AI Footprint** | **None** — Shortcut Manager runs 100% locally on macOS using Apple's native frameworks (`SwiftUI`, `AppKit`, `Carbon`, `ApplicationServices`), makes zero network requests, collects zero telemetry, and embeds no AI/LLM SDKs or API calls |

## Human vs. AI Responsibilities

### Human-Directed Architecture, UX & Review

- **Product scope & macOS citizenship rules**: Zero third-party dependencies, zero startup TCC permission popups (reading only `com.apple.symbolichotkeys` and domains registered in `com.apple.universalaccess` plus `NSGlobalDomain`), Carbon `RegisterEventHotKey` global hotkeys without requiring Input Monitoring, and automatic safety backups before the first write.
- **UI/UX architecture across iterations**: Three-pane layout, collapsible inspector, Spotlight-style omnibox filter bar with facet popovers, guarded hybrid edit model with `UndoManager` support, actionable conflict resolution, menu bar popover, and the Hold-⌘ cheat sheet overlay.
- **Security boundaries & acceptance**: Defining trust boundaries (such as Script Guard risk classification and explicit user review for imported profile scripts), reviewing changes, and manually verifying builds on macOS.

### AI-Assisted Implementation, Testing & Tooling

- **Application implementation & refactoring**: Writing and refactoring most Swift code across `ShortcutManager/` (shortcut providers, Carbon hotkey bridge, `ShortcutStore`, `ShortcutQuery`, `AppCoordinator`, `DesignTokens`, and SwiftUI/AppKit views).
- **Automated test suites**: Building unit and integration tests in `ShortcutManagerTests/` (isolated in-memory preferences backend, layout geometry test harness, fault-injection and boundary tests) and end-to-end UI tests in `ShortcutManagerUITests/` (`--ui-testing` XCUITest target).
- **Tooling, documentation & showcase site**: Generating build and asset scripts (`Config/generate_app_icon.swift`, `Makefile`), repository documentation, and the zero-dependency static showcase website and verification suite under `docs/`.
- **Structured review passes**: Running code, security, concurrency, and UX review passes to identify duplication or structural drift and plan follow-up refactoring phases.

## How This Project Was Built

Development follows an incremental, phased branch workflow rather than single-shot code generation:

1. **Core Foundation & Test Isolation**: Built the shortcut providers, backup snapshotting, and an in-memory preferences backend first so automated test runs never touch a developer's or user's real macOS shortcuts.
2. **Phased Security & Stability Hardening**: Ran dedicated hardening passes covering URL, CLI, and profile input validation, Script Guard review flows for imported scripts, secure backup directory permissions, corrupt-backup recovery, and Address/Undefined Behavior Sanitizer verification.
3. **Iterative UX & Accessibility Passes**: Evolved window sizing, omnibox filtering, keyboard navigation, sheet behavior, and VoiceOver/accessibility identifiers over focused, reviewable branches driven by hands-on macOS feedback.
4. **Audit & Refactor Cycles**: Followed rapid UX iteration with structured code and UX review passes and targeted refactor phases (extracting `DesignTokens`, shared UI components, pure `ShortcutQuery` filtering, and `AppCoordinator`) to keep the codebase maintainable.

## Verification & Quality Gates

AI-generated changes are validated through automated test suites and human verification rather than merged unreviewed:

- `make test` — Unit and integration test suite running against an isolated in-memory preferences backend.
- `make test-sanitize` — Unit tests executed with Address Sanitizer (ASan) and Undefined Behavior Sanitizer (UBSan) enabled.
- `make ui-test` — End-to-end `XCUITest` suite running the app in `--ui-testing` in-memory mode.
- `make test-site` — JavaScript syntax check and Node test suite (`docs/verify.test.mjs`) verifying CSP/security headers, asset integrity, and accessibility attributes for the showcase site.
- **Manual review & macOS testing** — Interactive verification of UI behavior, macOS permissions, and shortcut edits on a real macOS environment.

## Feedback & Auditing

Transparency is meant to make this project easier to audit and trust. You are encouraged to inspect the source code, run the test suites locally, and open an issue or pull request if you spot bugs, edge cases, or opportunities to improve the architecture.
