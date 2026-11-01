import Foundation

/// Asks macOS to re-read keyboard shortcut preferences without logging out.
enum SettingsActivator {
    /// Apple's private helper (undocumented). If it ever disappears, the UI falls back to "Log out to apply".
    static let toolPath = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"

    static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: toolPath) }

    /// Runs `activateSettings -u`. Returns false if the tool is missing, fails, or times out.
    static func activate(timeout: Duration = .seconds(10)) async -> Bool {
        guard isAvailable else { return false }
        let result = await Subprocess.run(executable: toolPath, arguments: ["-u"], timeout: timeout)
        return result.succeeded
    }
}
