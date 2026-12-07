import SwiftUI

enum SidebarItem: Hashable {
    case all
    case conflicts
    case systemAll
    case systemCategory(String)
    case appMenusAll
    case appMenuDomain(String)
    case custom

    static func icon(forSystemCategory category: String) -> String {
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
}

extension SidebarItem {
    var entryScope: ShortcutStore.EntryScope {
        switch self {
        case .all: .all
        case .conflicts: .conflicts
        case .systemAll: .systemAll
        case .systemCategory(let category): .systemCategory(category)
        case .appMenusAll: .appMenusAll
        case .appMenuDomain(let domain): .appMenuDomain(domain)
        case .custom: .custom
        }
    }

    var showsSourceFilter: Bool {
        self == .all || self == .conflicts
    }

    var showsStateFilter: Bool {
        self != .conflicts
    }

    var showsModifiedFilter: Bool {
        if case .systemCategory = self { return true }
        return self == .all || self == .conflicts || self == .systemAll
    }

    var showsCategoryFilter: Bool {
        switch self {
        case .systemCategory, .appMenuDomain:
            false
        case .all, .conflicts, .systemAll, .appMenusAll, .custom:
            true
        }
    }
}
