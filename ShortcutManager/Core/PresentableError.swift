import Foundation

/// User-facing error wrapper preserving title, message, and optional recovery guidance for SwiftUI alerts and banners.
struct PresentableError: Identifiable, LocalizedError, Equatable, Sendable {
    let id: UUID
    let title: String
    let message: String
    let recovery: String?

    var errorDescription: String? { message }
    var recoverySuggestion: String? { recovery }

    init(title: String = "Shortcut Manager", message: String, recovery: String? = nil, id: UUID = UUID()) {
        self.id = id
        self.title = title
        self.message = message
        self.recovery = recovery
    }

    init(_ error: Error, title: String = "Shortcut Manager") {
        if let presentable = error as? PresentableError {
            self.id = presentable.id
            self.title = title == "Shortcut Manager" ? presentable.title : title
            self.message = presentable.message
            self.recovery = presentable.recovery
            return
        }
        self.id = UUID()
        self.title = title
        if let localized = error as? LocalizedError {
            self.message = localized.errorDescription ?? error.localizedDescription
            self.recovery = localized.recoverySuggestion
        } else {
            self.message = error.localizedDescription
            self.recovery = (error as NSError).localizedRecoverySuggestion
        }
    }
}

/// Typed errors thrown by `ShortcutStore` mutations.
enum ShortcutStoreError: LocalizedError, Equatable, Sendable {
    case shutDown
    case customStorageCorrupted(detail: String)
    case customHotkeyNotFound(UUID)
    case safetyBackupFailed(detail: String)
    case customHotkeySaveFailed(detail: String)
    case invalidCustomHotkey(detail: String)
    case backupFailed(detail: String)
    case backupDeleteFailed(detail: String)
    case emptyBackupName
    case profileImportRolledBack(detail: String)
    case operationInProgress

    var errorDescription: String? {
        switch self {
        case .shutDown:
            "Shortcut Manager is shutting down and cannot save changes."
        case .customStorageCorrupted:
            "Custom hotkeys file is corrupted. Resolve or restore it before making changes."
        case .customHotkeyNotFound:
            "This custom hotkey no longer exists."
        case .safetyBackupFailed:
            "Couldn't create a safety backup, so no changes were made."
        case .customHotkeySaveFailed:
            "Couldn't save custom hotkeys."
        case .invalidCustomHotkey(let detail):
            detail.isEmpty ? "This custom hotkey has invalid fields." : detail
        case .backupFailed:
            "Backup failed."
        case .backupDeleteFailed:
            "Couldn't delete snapshot."
        case .emptyBackupName:
            "Backup name cannot be empty."
        case .profileImportRolledBack:
            "Profile import failed and was rolled back."
        case .operationInProgress:
            "A restore or import is in progress."
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .shutDown:
            "Reopen Shortcut Manager to continue making changes."
        case .customStorageCorrupted(let detail):
            detail.isEmpty
                ? "Restore a backup in Settings → Backups or repair the hotkeys file."
                : "\(detail) Restore a backup in Settings → Backups or repair the hotkeys file."
        case .customHotkeyNotFound:
            "Select another shortcut or create a new custom hotkey."
        case .safetyBackupFailed(let detail):
            detail.isEmpty ? "Check permissions on your Backups folder in Settings → Backups." : detail
        case .customHotkeySaveFailed(let detail):
            detail.isEmpty ? nil : detail
        case .invalidCustomHotkey:
            "Enter a valid name and action value without disallowed characters."
        case .backupFailed(let detail):
            detail.isEmpty ? nil : detail
        case .backupDeleteFailed(let detail):
            detail.isEmpty ? nil : detail
        case .emptyBackupName:
            "Enter a short description for the backup snapshot."
        case .profileImportRolledBack(let detail):
            detail.isEmpty ? "Your previous shortcuts were restored." : detail
        case .operationInProgress:
            "Wait for the current restore or import to finish, then try again."
        }
    }
}

/// Structured status feedback from running or testing a custom hotkey action.
struct ActionFeedback: Equatable, Sendable {
    let message: String
    let isError: Bool
    let hotkeyID: UUID?

    init(message: String, isError: Bool = false, hotkeyID: UUID? = nil) {
        self.message = message
        self.isError = isError
        self.hotkeyID = hotkeyID
    }
}
