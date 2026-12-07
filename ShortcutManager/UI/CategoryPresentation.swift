import Foundation

/// Category kind and SF Symbol metadata shared by the sidebar, the filter popover and `ShortcutQuery`.
enum CategoryPresentation {
    typealias Metadata = (kind: ShortcutCategoryKind, systemImage: String)

    private static let knownSystemCategories: Set<String> = Set(
        SymbolicHotKeysCatalog.all.map(\.category)
    ).union(["Other"])

    /// SF Symbol for a System Settings shortcut group (e.g. "Spotlight").
    static func systemCategoryIcon(_ category: String) -> String {
        switch category {
        case "Mission Control": "macwindow.on.rectangle"
        case "Screenshots": "camera.viewfinder"
        case "Spotlight": "magnifyingglass"
        case "Keyboard": "keyboard"
        case "Input Sources": "globe"
        case "Accessibility": "accessibility"
        case "Launchpad & Dock": "dock.rectangle"
        case "App Shortcuts": "menubar.arrow.up.rectangle"
        default: "gearshape"
        }
    }

    /// Category kind and SF Symbol for the display category (`displayName`) of an entry from `source`.
    /// `customActionKind` is the action kind of the backing custom hotkey (when `source` is `.custom`).
    static func metadata(
        for source: ShortcutSource,
        displayName: String,
        customActionKind: HotkeyAction.Kind?
    ) -> Metadata {
        switch source {
        case .system:
            return (.systemGroup, systemCategoryIcon(displayName))
        case .appMenu(let domain, _):
            return (.application, domain == PreferenceDomains.global ? "globe" : "app")
        case .custom:
            return (.actionType, customActionKind?.systemImage ?? "bolt.fill")
        }
    }

    /// Infers category kind and SF Symbol for a preserved category filter with 0 matches in the active scope.
    static func inferredMetadata(for categoryName: String) -> Metadata {
        if let actionKind = HotkeyAction.Kind.allCases.first(where: { $0.label == categoryName }) {
            return (.actionType, actionKind.systemImage)
        }
        if categoryName == "All Applications" {
            return (.application, "globe")
        }
        if knownSystemCategories.contains(categoryName) {
            return (.systemGroup, systemCategoryIcon(categoryName))
        }
        return (.application, "tag")
    }
}
