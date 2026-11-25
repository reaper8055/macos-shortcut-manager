import Foundation

/// Persists custom hotkeys to ~/Library/Application Support/ShortcutManager/hotkeys.json.
struct CustomHotkeyStorage: Sendable {
    let fileURL: URL

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShortcutManager", isDirectory: true)
    }

    static let `default` = CustomHotkeyStorage(fileURL: defaultDirectory.appendingPathComponent("hotkeys.json"))

    enum StorageError: LocalizedError {
        case unreadable(URL, Error)
        case corrupted(URL, quarantineURL: URL?, Error)

        var errorDescription: String? {
            switch self {
            case .unreadable(let url, let error):
                "Couldn't read custom hotkeys at \(url.lastPathComponent): \(error.localizedDescription)"
            case .corrupted(let url, let quarantineURL, let error):
                if let quarantineURL {
                    "Custom hotkeys file \(url.lastPathComponent) is corrupted (\(error.localizedDescription)). A copy was quarantined at \(quarantineURL.lastPathComponent)."
                } else {
                    "Custom hotkeys file \(url.lastPathComponent) is corrupted (\(error.localizedDescription))."
                }
            }
        }
    }

    func load() throws -> [CustomHotkey] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            if Self.isFileNotFoundError(error) {
                return []
            }
            let quarantineURL = quarantineCorruptedFile()
            if quarantineURL != nil {
                throw StorageError.corrupted(fileURL, quarantineURL: quarantineURL, error)
            }
            throw StorageError.unreadable(fileURL, error)
        }

        do {
            return try JSONDecoder().decode([CustomHotkey].self, from: data)
        } catch {
            let quarantineURL = quarantineCorruptedFile()
            throw StorageError.corrupted(fileURL, quarantineURL: quarantineURL, error)
        }
    }

    private static func isFileNotFoundError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == ENOENT {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isFileNotFoundError(underlying)
        }
        return false
    }

    private func quarantineCorruptedFile() -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let timestamp = formatter.string(from: Date())
        let dir = fileURL.deletingLastPathComponent()
        var candidate = dir.appendingPathComponent("\(fileURL.lastPathComponent).\(timestamp).corrupted")
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(fileURL.lastPathComponent).\(timestamp)-\(n).corrupted")
            n += 1
        }
        do {
            try fm.copyItem(at: fileURL, to: candidate)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: candidate.path)
            return candidate
        } catch {
            return nil
        }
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
