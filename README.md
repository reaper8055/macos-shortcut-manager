# Shortcut Manager for macOS

A native SwiftUI macOS application (main window + menu bar icon) that lets you inspect, search, create, and manage all OS-level keyboard shortcuts in one place — built with **zero third-party dependencies** using only Apple's system frameworks.

**[Features](#features)** · **[Permissions & Privacy](#permissions--privacy)** · **[Building & Running](#building--running)** · **[AI Disclosure](AI_DISCLOSURE.md)**

## Features

1. **System Shortcuts (`com.apple.symbolichotkeys`)** — View, rebind, enable/disable, or reset shortcuts from *System Settings → Keyboard → Keyboard Shortcuts* (Mission Control, Spotlight, Screenshots, Accessibility, Input Sources, Spaces). Changes apply immediately via `activateSettings -u`.
2. **App Menu Shortcuts (`NSUserKeyEquivalents`)** — Create and edit custom menu item shortcuts for all applications (`NSGlobalDomain`) or specific apps, including nested menu paths (`Menu>Submenu>Item`) and live menu-bar inspection of running apps via Accessibility.
3. **Custom Global Hotkeys (Carbon `RegisterEventHotKey`)** — Register system-wide hotkeys that launch apps, open URLs/files, run `/bin/zsh` scripts, run AppleScripts, or run Apple Shortcuts workflows. Requires no Accessibility or Input Monitoring permissions.
4. **Conflict Detection** — Automatically detects overlapping shortcuts across system shortcuts, global app menu shortcuts, per-app shortcuts, and custom hotkeys.
5. **Safety Backups & Restore** — Automatically snapshots `com.apple.symbolichotkeys` and all `NSUserKeyEquivalents` domains before the first change to `~/Library/Application Support/ShortcutManager/Backups/`.
6. **JSON Profiles** — Export and import portable shortcut profiles with a diff preview.
7. **Hold-⌘ Cheat Sheet** — Hold ⌘ for 1 second in any application to display a floating overlay of that app's menu bar shortcuts.

## Permissions & Privacy

Shortcut Manager runs locally with zero network access and only requests macOS permissions when a specific feature requires them:

- **No Startup Permission Prompts**: On launch, Shortcut Manager reads `~/Library/Preferences/com.apple.symbolichotkeys.plist` and only those app preference domains registered in `com.apple.universalaccess` (`com.apple.custommenu.apps`) plus `NSGlobalDomain`. It never scans TCC-protected media preference domains (such as `com.apple.Music`, which would otherwise trigger an Apple Music / Media Library permission prompt via `cfprefsd`).
- **Accessibility (Optional)**: Only requested if you use the **Pick from Running App…** menu inspector or the **Hold-⌘ Cheat Sheet** overlay (`AXUIElement` inspection of another app's menu bar). Managing system shortcuts, app menu shortcuts by title, and custom global hotkeys (`RegisterEventHotKey`) works without Accessibility access.
- **Automation / Apple Events (Optional)**: Only requested if you create and trigger a custom hotkey whose action runs an AppleScript targeting another app.
- **Ad-Hoc Signing (`CODE_SIGN_IDENTITY = -`)**: Development builds are ad-hoc signed, so macOS treats each rebuild as a new code signature and resets granted Accessibility and Automation (Apple Events) TCC permissions across rebuilds unless you configure a stable signing identity.

## Building & Running

No external tools or packages are needed for the macOS app — only Xcode:

```bash
make build          # Debug build (ShortcutManager.app)
make release        # Release build (ShortcutManager.app)
make test           # Run unit test suite (uses an in-memory preferences backend; never touches real user settings)
make test-sanitize  # Run unit tests with Address Sanitizer and Undefined Behavior Sanitizer enabled
make ui-test        # Run XCUITest suite (ShortcutManagerUITests)
make run            # Build and launch ShortcutManager.app
make clean          # Remove build/ derived data directory
make icon           # Regenerate app & menu bar icons (CONCEPT=A|B|C, default A) and sync to docs/assets/
make screenshots    # Regenerate showcase screenshots into docs/assets/screenshots/
```

You can also open `ShortcutManager.xcodeproj` directly in Xcode.

### Showcase Website (`docs/`)

`make site` and `make test-site` require **Node.js** (or **Nix**, which the `Makefile` invokes automatically via `shell.nix` when `node` is not on `PATH`):

```bash
make site       # Serve docs/ locally at http://localhost:8080 (override with PORT=...)
make test-site  # Syntax-check docs/app.js and run docs/verify.test.mjs
```

## AI Disclosure

Shortcut Manager is developed in **Google Antigravity** using **Google Gemini** and **Anthropic Claude (Opus & Sonnet)** models, with human-directed architecture, UX design, security boundaries, and code review across phased implementation, hardening, and testing iterations.

The shipped macOS app itself contains **no AI/LLM features, SDKs, or network calls** — it runs 100% locally using Apple's native system frameworks.

For a full breakdown of tools, models, human-vs-AI responsibilities, and verification safeguards, see **[AI_DISCLOSURE.md](AI_DISCLOSURE.md)**.
