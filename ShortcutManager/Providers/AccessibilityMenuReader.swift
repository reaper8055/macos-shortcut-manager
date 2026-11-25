import AppKit
import ApplicationServices

/// A menu item read from another app via the Accessibility API.
struct MenuItemInfo: Identifiable, Hashable, Sendable {
    let id: UUID = UUID()
    /// Menu path, e.g. ["File", "Export…"].
    let path: [String]
    let combo: KeyCombo?
    let isEnabled: Bool

    var title: String { path.last ?? "" }
    var topMenu: String { path.first ?? "" }
    var displayPath: String { path.joined(separator: " ▸ ") }
}

/// Walks an application's menu bar with AXUIElement. Requires the Accessibility permission.
enum AccessibilityMenuReader {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Reads the full menu tree of the app with `pid`. Blocking; call off the main thread.
    static func readMenuItems(
        pid: pid_t,
        layout: KeyboardLayout,
        maxDepth: Int = 4,
        timeout: Duration = .seconds(5)
    ) -> [MenuItemInfo] {
        guard !Task.isCancelled else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let menuBar = copyElement(app, kAXMenuBarAttribute) else { return [] }
        let deadline = ContinuousClock.now + timeout
        var result: [MenuItemInfo] = []
        // Skip the Apple menu (first item); it's the same for every app.
        let topItems = copyElements(menuBar, kAXChildrenAttribute)
        for top in topItems.dropFirst() {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { break }
            guard let title = copyString(top, kAXTitleAttribute), !title.isEmpty else { continue }
            let menus = copyElements(top, kAXChildrenAttribute)
            collect(menus: menus, path: [title], depth: 1, maxDepth: maxDepth, layout: layout, deadline: deadline, into: &result)
        }
        return result
    }

    private static func collect(
        menus: [AXUIElement],
        path: [String],
        depth: Int,
        maxDepth: Int,
        layout: KeyboardLayout,
        deadline: ContinuousClock.Instant,
        into result: inout [MenuItemInfo]
    ) {
        guard depth <= maxDepth, !Task.isCancelled, ContinuousClock.now < deadline else { return }
        // A menu bar item / submenu item holds an AXMenu child containing its items.
        for menu in menus {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return }
            for item in copyElements(menu, kAXChildrenAttribute) {
                guard !Task.isCancelled, ContinuousClock.now < deadline else { return }
                guard let title = copyString(item, kAXTitleAttribute), !title.isEmpty else { continue }
                let itemPath = path + [title]
                let submenu = copyElements(item, kAXChildrenAttribute)
                if !submenu.isEmpty {
                    collect(menus: submenu, path: itemPath, depth: depth + 1, maxDepth: maxDepth, layout: layout, deadline: deadline, into: &result)
                } else {
                    let enabled = copyBool(item, kAXEnabledAttribute) ?? true
                    result.append(MenuItemInfo(path: itemPath, combo: combo(of: item, layout: layout), isEnabled: enabled))
                }
            }
        }
    }

    private static func combo(of item: AXUIElement, layout: KeyboardLayout) -> KeyCombo? {
        combo(
            cmdVirtualKey: copyInt(item, kAXMenuItemCmdVirtualKeyAttribute),
            cmdChar: copyString(item, kAXMenuItemCmdCharAttribute),
            cmdModifiers: copyInt(item, kAXMenuItemCmdModifiersAttribute) ?? 0,
            cmdGlyph: copyInt(item, kAXMenuItemCmdGlyphAttribute),
            layout: layout
        )
    }

    static func combo(
        cmdVirtualKey: Int?,
        cmdChar: String?,
        cmdModifiers: Int,
        cmdGlyph: Int?,
        layout: KeyboardLayout
    ) -> KeyCombo? {
        var mods = Modifiers(axMenuModifiers: cmdModifiers)
        if let vk = cmdVirtualKey, vk >= 0, vk < 0xFFFF {
            return KeyCombo(keyCode: UInt16(vk), modifiers: mods)
        }
        if let char = cmdChar, !char.isEmpty {
            if let special = SpecialKeys.byUserKeyEquivalent[char] {
                return KeyCombo(keyCode: special.keyCode, modifiers: mods)
            }
            if char != char.lowercased() && char.lowercased() != char.uppercased() {
                mods.insert(.shift)
            }
            if let code = layout.keyCode(for: char) {
                return KeyCombo(keyCode: code, modifiers: mods)
            }
            if let shiftedCode = layout.shiftedKeyCode(for: char) {
                mods.insert(.shift)
                return KeyCombo(keyCode: shiftedCode, modifiers: mods)
            }
        }
        if let glyph = cmdGlyph, let code = glyphKeyCodes[glyph] {
            return KeyCombo(keyCode: code, modifiers: mods)
        }
        return nil
    }

    /// Carbon menu glyph constants (Menus.h) → virtual key codes.
    private static let glyphKeyCodes: [Int: UInt16] = [
        0x02: 48,   // tab right
        0x04: 76,   // enter
        0x09: 49,   // space
        0x0A: 117,  // delete right
        0x0B: 36,   // return
        0x17: 51,   // delete left
        0x1B: 53,   // escape
        0x61: 49,   // blank (space)
        0x62: 116,  // page up
        0x64: 123,  // left arrow
        0x65: 124,  // right arrow
        0x66: 115,  // northwest arrow (home)
        0x67: 114,  // help
        0x68: 126,  // up arrow
        0x69: 119,  // southeast arrow (end)
        0x6A: 125,  // down arrow
        0x6B: 121,  // page down
        0x6F: 122, 0x70: 120, 0x71: 99, 0x72: 118, 0x73: 96, 0x74: 97,     // F1–F6
        0x75: 98, 0x76: 100, 0x77: 101, 0x78: 109, 0x79: 103, 0x7A: 111,   // F7–F12
        0x87: 105, 0x88: 107, 0x89: 113,                                   // F13–F15
    ]

    // MARK: Type-safe AX attribute accessors

    private static func copyRawAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func asAXElement(_ object: AnyObject) -> AXUIElement? {
        guard CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(object, to: AXUIElement.self)
    }

    private static func copyElement(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let raw = copyRawAttribute(element, name) else { return nil }
        return asAXElement(raw)
    }

    private static func copyElements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let array = copyRawAttribute(element, name) as? [AnyObject] else { return [] }
        return array.compactMap(asAXElement)
    }

    private static func copyString(_ element: AXUIElement, _ name: String) -> String? {
        copyRawAttribute(element, name) as? String
    }

    private static func copyInt(_ element: AXUIElement, _ name: String) -> Int? {
        (copyRawAttribute(element, name) as? NSNumber)?.intValue
    }

    private static func copyBool(_ element: AXUIElement, _ name: String) -> Bool? {
        (copyRawAttribute(element, name) as? NSNumber)?.boolValue
    }
}
