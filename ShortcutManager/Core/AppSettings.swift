import Foundation

/// Centralized `UserDefaults` keys and default values used across the application.
enum AppSettingsKey {
    static let showMenuBarIcon = "showMenuBarIcon"
    static let hideDockIconWhenClosed = "hideDockIconWhenClosed"
    static let cheatSheetEnabled = "cheatSheetEnabled"
    static let cheatSheetHoldDuration = "cheatSheetHoldDuration"
    static let customHotkeysPaused = "customHotkeysPaused"

    static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            hideDockIconWhenClosed: true,
            cheatSheetEnabled: true,
            cheatSheetHoldDuration: 1.0,
            showMenuBarIcon: true,
            customHotkeysPaused: false,
        ])
    }
}
