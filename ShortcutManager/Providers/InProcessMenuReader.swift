import AppKit

/// Reads Shortcut Manager's own `NSApp.mainMenu` in-process without needing Accessibility permissions.
@MainActor
enum InProcessMenuReader {
    static func readInProcessMenuItems(layout: KeyboardLayout) -> [MenuItemInfo] {
        var result: [MenuItemInfo] = []
        if let mainMenu = NSApp.mainMenu {
            for top in mainMenu.items.dropFirst() {
                guard let sub = top.submenu else { continue }
                let topTitle = top.title.isEmpty ? sub.title : top.title
                guard !topTitle.isEmpty else { continue }
                collectNSMenu(menu: sub, path: [topTitle], depth: 1, maxDepth: 4, layout: layout, into: &result)
            }
        }
        if !result.isEmpty { return result }

        // Fallback sample items if mainMenu has not populated yet
        return [
            MenuItemInfo(path: ["File", "New Custom Hotkey…"], combo: KeyCombo(keyCode: 45, modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["File", "New App Menu Shortcut…"], combo: KeyCombo(keyCode: 45, modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["File", "Import Profile…"], combo: KeyCombo(keyCode: 31, modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["File", "Export Profile…"], combo: KeyCombo(keyCode: 14, modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["View", "Reload Shortcuts"], combo: KeyCombo(keyCode: 15, modifiers: [.command]), isEnabled: true),
        ]
    }

    static func collectNSMenu(
        menu: NSMenu,
        path: [String],
        depth: Int,
        maxDepth: Int,
        layout: KeyboardLayout,
        into result: inout [MenuItemInfo]
    ) {
        guard depth <= maxDepth else { return }
        for item in menu.items where !item.isSeparatorItem && !item.isHidden {
            let title = item.title
            guard !title.isEmpty else { continue }
            let nextPath = path + [title]
            if let sub = item.submenu {
                collectNSMenu(menu: sub, path: nextPath, depth: depth + 1, maxDepth: maxDepth, layout: layout, into: &result)
            } else if let combo = KeyCombo(
                menuKey: item.keyEquivalent,
                modifiers: Modifiers(eventFlags: item.keyEquivalentModifierMask),
                layout: layout
            ) {
                result.append(MenuItemInfo(path: nextPath, combo: combo, isEnabled: item.isEnabled))
            }
        }
    }
}
