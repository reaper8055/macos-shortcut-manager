import AppKit
import ApplicationServices
import ServiceManagement

enum Permissions {
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that adds this app to Privacy & Security → Accessibility.
    @discardableResult
    static func requestAccessibility() -> Bool {
        // "AXTrustedCheckOptionPrompt" == kAXTrustedCheckOptionPrompt (string literal avoids a non-Sendable global).
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    @discardableResult
    @MainActor
    static func openAccessibilitySettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }
}

enum LaunchAtLogin {
    enum Status: Equatable, Sendable {
        case enabled
        case requiresApproval
        case disabled
    }

    static var status: Status {
        switch SMAppService.mainApp.status {
        case .enabled:
            .enabled
        case .requiresApproval:
            .requiresApproval
        case .notRegistered, .notFound:
            .disabled
        @unknown default:
            .disabled
        }
    }

    static var isEnabled: Bool { status == .enabled }

    @discardableResult
    @MainActor
    static func openLoginItemsSettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
