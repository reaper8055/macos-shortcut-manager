import Foundation

/// Persists custom hotkeys to ~/Library/Application Support/ShortcutManager/hotkeys.json.
struct CustomHotkeyStorage: Sendable {
    let fileURL: URL

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShortcutManager", isDirectory: true)
    }

    static let `default` = CustomHotkeyStorage(fileURL: defaultDirectory.appendingPathComponent("hotkeys.json"))

    func load() -> [CustomHotkey] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([CustomHotkey].self, from: data)) ?? []
    }

    func save(_ hotkeys: [CustomHotkey]) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(hotkeys).write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    static func entry(for hotkey: CustomHotkey) -> ShortcutEntry {
        ShortcutEntry(source: .custom(hotkey.id), title: hotkey.name, category: "Custom Hotkeys",
                      combo: hotkey.combo, isEnabled: hotkey.isEnabled)
    }
}
