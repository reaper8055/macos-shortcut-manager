import Observation
import SwiftUI

/// Sheets that can be opened from menus / toolbar.
enum PresentedSheet: Identifiable, Hashable {
    case newCustomHotkey
    case newAppMenuShortcut(domain: String?)
    case profile(ProfileSheet)

    var id: String {
        switch self {
        case .newCustomHotkey: "newCustom"
        case .newAppMenuShortcut(let d): "newMenu.\(d ?? "")"
        case .profile(let sheet): "profile.\(sheet.id)"
        }
    }
}

/// Pending navigation blocked by unsaved detail edits.
enum PendingNavigation: Equatable {
    case selectEntry(String?)
    case selectSidebar(SidebarItem?)
    case navigate(sidebar: SidebarItem?, entryID: String?, clearFilters: Bool)
    case hideInspector
}

/// UI-only state shared between the main window, menu bar and commands.
@MainActor
@Observable
final class UIState {
    var sidebar: SidebarItem? = .all
    var selectedEntryID: String?
    var presentedSheet: PresentedSheet?
    var searchText = ""
    var comboFilter: KeyCombo?
    var sourceFilter: ShortcutSourceFilter = .all
    var categoryFilter: String? = nil
    var enabledFilter: ShortcutEnabledFilter = .all
    var modifiedOnly: Bool = false
    var searchFocusNonce: Int = 0
    var hasUnsavedDetailEdits = false
    var pendingNavigation: PendingNavigation?
    var discardDraftNonce = 0
    /// Whether the trailing detail inspector of the main window is shown.
    var isInspectorPresented = true
    /// Bumped by the menu bar controller each time the popover opens so its search field takes focus.
    var menuBarFocusNonce = 0

    var filterCriteria: ShortcutFilterCriteria {
        ShortcutFilterCriteria(
            query: searchText,
            comboFilter: comboFilter,
            sourceFilter: sourceFilter,
            categoryFilter: categoryFilter,
            enabledFilter: enabledFilter,
            modifiedOnly: modifiedOnly
        )
    }

    var hasActiveFilters: Bool {
        !filterCriteria.isEmpty
    }

    func clearAllFilters() {
        searchText = ""
        comboFilter = nil
        sourceFilter = .all
        categoryFilter = nil
        enabledFilter = .all
        modifiedOnly = false
    }

    /// Resets any facet the target sidebar scope does not expose, so a hidden control can never
    /// keep silently filtering the list (e.g. `State: Disabled` surviving a switch to Conflicts).
    private func sanitizeFilters(for targetSidebar: SidebarItem?) {
        switch targetSidebar {
        case .all, .conflicts, nil:
            break
        case .systemAll, .systemCategory, .appMenusAll, .appMenuDomain, .custom:
            sourceFilter = .all
        }
        switch targetSidebar {
        case .systemCategory, .appMenuDomain:
            categoryFilter = nil
        case .all, .conflicts, .systemAll, .appMenusAll, .custom, nil:
            break
        }
        if let targetSidebar {
            if !targetSidebar.showsStateFilter {
                enabledFilter = .all
            }
            if !targetSidebar.showsModifiedFilter {
                modifiedOnly = false
            }
        }
    }

    /// Opens the New Custom Hotkey sheet unless another sheet is already presented.
    func presentNewCustomHotkey() {
        guard presentedSheet == nil else { return }
        presentedSheet = .newCustomHotkey
    }

    /// Opens the New App Menu Shortcut sheet (pre-targeting the selected app sidebar domain) unless
    /// another sheet is already presented.
    func presentNewAppMenuShortcut() {
        guard presentedSheet == nil else { return }
        if case .appMenuDomain(let domain) = sidebar {
            presentedSheet = .newAppMenuShortcut(domain: domain)
        } else {
            presentedSheet = .newAppMenuShortcut(domain: nil)
        }
    }

    func requestSelectEntry(_ id: String?) {
        guard id != selectedEntryID else { return }
        if hasUnsavedDetailEdits {
            pendingNavigation = .selectEntry(id)
        } else {
            selectedEntryID = id
        }
    }

    /// Shows or hides the inspector. Hiding it tears down the detail editor, so unsaved edits are
    /// protected behind the same discard confirmation as other navigation.
    func requestSetInspectorPresented(_ presented: Bool) {
        guard presented != isInspectorPresented else { return }
        if !presented, hasUnsavedDetailEdits {
            pendingNavigation = .hideInspector
        } else {
            isInspectorPresented = presented
        }
    }

    func requestSelectSidebar(_ item: SidebarItem?) {
        guard item != sidebar else { return }
        if hasUnsavedDetailEdits {
            pendingNavigation = .selectSidebar(item)
        } else {
            sanitizeFilters(for: item)
            sidebar = item
        }
    }

    func requestNavigate(sidebar targetSidebar: SidebarItem? = nil, selecting entryID: String? = nil, clearFilters: Bool = true) {
        if hasUnsavedDetailEdits {
            pendingNavigation = .navigate(sidebar: targetSidebar, entryID: entryID, clearFilters: clearFilters)
        } else {
            applyNavigation(sidebar: targetSidebar, entryID: entryID, clearFilters: clearFilters)
        }
    }

    private func applyNavigation(sidebar targetSidebar: SidebarItem?, entryID: String?, clearFilters: Bool) {
        if clearFilters {
            clearAllFilters()
        } else if let targetSidebar {
            sanitizeFilters(for: targetSidebar)
        }
        if let targetSidebar {
            sidebar = targetSidebar
        }
        selectedEntryID = entryID
    }

    func confirmDiscardPendingNavigation() {
        guard let pending = pendingNavigation else { return }
        pendingNavigation = nil
        hasUnsavedDetailEdits = false
        discardDraftNonce &+= 1
        switch pending {
        case .selectEntry(let id):
            selectedEntryID = id
        case .selectSidebar(let item):
            sanitizeFilters(for: item)
            sidebar = item
        case .navigate(let targetSidebar, let entryID, let clearFilters):
            applyNavigation(sidebar: targetSidebar, entryID: entryID, clearFilters: clearFilters)
        case .hideInspector:
            isInspectorPresented = false
        }
    }

    func cancelPendingNavigation() {
        pendingNavigation = nil
    }

    func reconcileSelection(visibleEntryIDs: Set<String>, existingEntryIDs: Set<String>? = nil) {
        if let selectedEntryID, !visibleEntryIDs.contains(selectedEntryID) {
            let stillExists = existingEntryIDs?.contains(selectedEntryID) ?? false
            if hasUnsavedDetailEdits && stillExists {
                return
            }
            self.selectedEntryID = nil
            hasUnsavedDetailEdits = false
            if case .selectEntry = pendingNavigation {
                pendingNavigation = nil
            }
        }
    }
}
