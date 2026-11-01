import AppKit
import os

/// Executes hotkey actions. Scripts run in child processes off the main thread via `Subprocess`.
enum ActionRunner {
    static let logger = Logger(subsystem: "com.grimreaper.ShortcutManager", category: "actions")

    struct Result: Sendable {
        var success: Bool
        var output: String
    }

    @MainActor
    static func run(_ action: HotkeyAction) async -> Result {
        switch action.kind {
        case .launchApp:
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: action.value) else {
                return Result(success: false, output: "App not found: \(action.value)")
            }
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return Result(success: true, output: "")
            } catch {
                return Result(success: false, output: error.localizedDescription)
            }

        case .openURL:
            let trimmed = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                return Result(success: false, output: "Invalid URL")
            }
            let url: URL? = trimmed.hasPrefix("/") || trimmed.hasPrefix("~")
                ? URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
                : URL(string: trimmed)
            guard let url,
                  let scheme = url.scheme?.lowercased(),
                  scheme != "javascript",
                  scheme != "data" else {
                return Result(success: false, output: "Invalid or blocked URL scheme")
            }
            let ok = NSWorkspace.shared.open(url)
            return Result(success: ok, output: ok ? "" : "Could not open \(trimmed)")

        case .shellScript:
            return await runProcess("/bin/zsh", ["-c", action.value])

        case .appleScript:
            return await runProcess("/usr/bin/osascript", ["-e", action.value])

        case .runShortcut:
            let name = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty,
                  name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                return Result(success: false, output: "Invalid shortcut name")
            }
            return await runProcess("/usr/bin/shortcuts", ["run", "--", name])
        }
    }

    /// Names of the user's Shortcuts (via the built-in `shortcuts` CLI).
    static func listShortcuts() async -> [String] {
        let result = await runProcess("/usr/bin/shortcuts", ["list"], timeout: .seconds(15))
        guard result.success else { return [] }
        return result.output
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty }
            .sorted()
    }

    static func runProcess(_ path: String, _ args: [String], timeout: Duration = .seconds(60)) async -> Result {
        let res = await Subprocess.run(executable: path, arguments: args, timeout: timeout)
        logger.info("\(path, privacy: .public) exited \(res.exitCode) timedOut=\(res.timedOut)")
        let output = res.timedOut ? "Timed out. \(res.output)" : res.output
        return Result(success: res.succeeded, output: output)
    }
}
