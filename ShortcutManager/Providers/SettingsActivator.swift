import Foundation
import os

/// Asks macOS to re-read keyboard shortcut preferences without logging out.
enum SettingsActivator {
    private static let logger = Logger(subsystem: "com.grimreaper.ShortcutManager", category: "settings")

    /// Apple's private helper (undocumented). If it ever disappears, the UI falls back to "Log out to apply".
    static let toolPath = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"

    static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: toolPath) }

    /// Runs `activateSettings -u`. Returns false if the tool is missing, fails, or times out.
    static func activate(timeout: Duration = .seconds(10)) async -> Bool {
        guard isAvailable else {
            logger.warning("activateSettings helper is unavailable at \(toolPath, privacy: .public)")
            return false
        }
        let result = await Subprocess.run(
            executable: toolPath,
            arguments: ["-u"],
            timeout: timeout,
            environmentMode: .minimal
        )
        if !result.succeeded {
            if result.timedOut {
                logger.error("activateSettings timed out (exitCode=\(result.exitCode), output=\(result.output, privacy: .public))")
            } else {
                logger.error("activateSettings failed with exitCode=\(result.exitCode), output=\(result.output, privacy: .public)")
            }
        }
        return result.succeeded
    }
}
