import Foundation

/// Available app & menu bar icon styles bundled in `Assets.xcassets`.
enum AppIconVariant: String, CaseIterable, Identifiable {
    case optionA = "A"
    case optionB = "B"
    case optionC = "C"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionA: "Indigo Key"
        case .optionB: "Silver Key"
        case .optionC: "Tactile 3D"
        }
    }

    var subtitle: String {
        switch self {
        case .optionA: "Midnight & Indigo"
        case .optionB: "Silver Aluminum"
        case .optionC: "Cobalt & Ivory"
        }
    }

    var appIconImageName: String { "AppIcon\(rawValue)" }
    var menuBarImageName: String { "MenuBarIcon\(rawValue)" }
}

/// Centralized `UserDefaults` keys and default values used across the application.
enum AppSettingsKey {
    static let showMenuBarIcon = "showMenuBarIcon"
    static let hideDockIconWhenClosed = "hideDockIconWhenClosed"
    static let cheatSheetEnabled = "cheatSheetEnabled"
    static let cheatSheetHoldDuration = "cheatSheetHoldDuration"
    static let customHotkeysPaused = "customHotkeysPaused"
    static let iconVariant = "iconVariant"

    static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            hideDockIconWhenClosed: true,
            cheatSheetEnabled: true,
            cheatSheetHoldDuration: 1.0,
            showMenuBarIcon: true,
            customHotkeysPaused: false,
            iconVariant: AppIconVariant.optionA.rawValue,
        ])
    }
}
