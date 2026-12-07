import Observation
import SwiftUI

/// Identifiers of the SwiftUI scenes the app declares.
enum SceneID {
    static let main = "main"

    /// True for the main window's `NSWindow.identifier`. SwiftUI derives it from the scene id and appends a
    /// suffix (e.g. `"main-AppWindow-1"`), so match the bare id or the `"main-"` prefix. Never overwrite
    /// `NSWindow.identifier` to normalise it: SwiftUI relies on its own value for window de-duplication.
    static func isMainWindowIdentifier(_ raw: String?) -> Bool {
        guard let raw else { return false }
        return raw == main || raw.hasPrefix("\(main)-")
    }
}

/// Owns the app-wide model objects and the window-presentation entry points shared by the SwiftUI scenes,
/// the menu bar controller and the `AppDelegate`.
@MainActor
@Observable
final class AppCoordinator {
    let store: ShortcutStore
    let ui: UIState
    /// Becomes true once `registerSceneActions` ran, so `ShortcutCommands.body` schedules it at most once per launch.
    private(set) var hasRegisteredSceneActions = false

    init(store: ShortcutStore, ui: UIState) {
        self.store = store
        self.ui = ui
    }

    /// Records the SwiftUI window-opening actions (only if no scene registered them yet) and flips
    /// `hasRegisteredSceneActions`. Safe to call repeatedly.
    func registerSceneActions(
        openMainWindow: @escaping @MainActor () -> Void,
        openSettings: @escaping @MainActor () -> Void
    ) {
        if AppDelegate.openMainWindowAction == nil {
            AppDelegate.registerOpenMainWindowAction(openMainWindow)
        }
        if AppDelegate.openSettingsWindowAction == nil {
            AppDelegate.registerOpenSettingsWindowAction(openSettings)
        }
        hasRegisteredSceneActions = true
    }

    /// Brings the main window forward, opening it through `openMainWindow` (and remembering that action) when needed.
    func showMainWindow(using openMainWindow: (@MainActor () -> Void)? = nil) {
        if let openMainWindow {
            AppDelegate.registerOpenMainWindowAction(openMainWindow)
        }
        AppDelegate.showMainWindow(using: openMainWindow)
    }

    func showSettingsWindow() {
        AppDelegate.showSettingsWindow()
    }
}
