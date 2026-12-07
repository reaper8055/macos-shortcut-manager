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

    static let defaultHoldDuration: Double = 1.0
    static let holdDurationRange: ClosedRange<Double> = 0.4...3.0

    /// Clamps hold duration to `holdDurationRange`, falling back to `defaultHoldDuration` for non-finite or non-positive values.
    static func clampedHoldDuration(from raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return defaultHoldDuration }
        return min(max(raw, holdDurationRange.lowerBound), holdDurationRange.upperBound)
    }

    /// Reads the configured `AppIconVariant` from `defaults`, falling back to `.optionA`.
    static func iconVariant(in defaults: UserDefaults = .standard) -> AppIconVariant {
        AppIconVariant(rawValue: defaults.string(forKey: iconVariant) ?? "") ?? .optionA
    }

    /// Whether the menu bar status item is shown. Falls back to `true` when the key was never written
    /// (also for `UserDefaults` suites that did not call `registerDefaults`).
    static func showMenuBarIcon(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showMenuBarIcon) as? Bool ?? true
    }

    static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            hideDockIconWhenClosed: true,
            cheatSheetEnabled: true,
            cheatSheetHoldDuration: defaultHoldDuration,
            showMenuBarIcon: true,
            customHotkeysPaused: false,
            iconVariant: AppIconVariant.optionA.rawValue,
        ])
    }
}
