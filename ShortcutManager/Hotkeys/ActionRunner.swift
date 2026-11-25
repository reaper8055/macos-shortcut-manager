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
            switch validateOpenURL(action.value) {
            case .success(let url):
                let ok = NSWorkspace.shared.open(url)
                return Result(success: ok, output: ok ? "" : "Could not open \(action.value.trimmingCharacters(in: .whitespacesAndNewlines))")
            case .failure(let message):
                return Result(success: false, output: message)
            }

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

    private static let blockedLocalExtensions: Set<String> = [
        "app", "command", "sh", "zsh", "bash", "scpt", "scptd", "applescript",
        "workflow", "pkg", "dmg", "osa", "tool", "py", "rb", "pl", "js", "mjs", "jar"
    ]

    private static let blockedBundlePathExtensions: Set<String> = [
        "app", "scptd", "workflow"
    ]

    enum URLValidationResult {
        case success(URL)
        case failure(String)
    }

    static func validateOpenURL(_ rawValue: String) -> URLValidationResult {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            return .failure("Invalid URL")
        }

        let url: URL? = trimmed.hasPrefix("/") || trimmed.hasPrefix("~")
            ? URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
            : URL(string: trimmed)

        guard let url, let scheme = url.scheme?.lowercased() else {
            return .failure("Invalid or unsupported URL")
        }

        if scheme == "http" || scheme == "https" {
            guard let host = url.host, !host.isEmpty else {
                return .failure("Invalid HTTP(S) URL")
            }
            return .success(url)
        }

        if url.isFileURL {
            guard isSafeLocalFileURL(url) else {
                return .failure("Blocked executable, script, or application target")
            }
            return .success(url)
        }

        return .failure("Blocked URL scheme '\(scheme)': only http, https, and safe local files are allowed")
    }

    private static func isSafeLocalFileURL(_ url: URL) -> Bool {
        let fm = FileManager.default
        let standardized = url.standardizedFileURL
        let resolved = standardized.resolvingSymlinksInPath().standardizedFileURL

        for candidate in [standardized, resolved] {
            if blockedLocalExtensions.contains(candidate.pathExtension.lowercased()) {
                return false
            }
            if candidate.pathComponents.contains(where: { component in
                let ext = (component as NSString).pathExtension.lowercased()
                return blockedBundlePathExtensions.contains(ext)
            }) {
                return false
            }
        }

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue {
            if let perms = (try? fm.attributesOfItem(atPath: resolved.path)[.posixPermissions] as? NSNumber)?.intValue,
               (perms & 0o111) != 0 {
                return false
            }
            if fm.isExecutableFile(atPath: resolved.path) {
                return false
            }
        }

        return true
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
