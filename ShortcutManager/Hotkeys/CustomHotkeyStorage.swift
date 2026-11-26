import Foundation

/// Persists custom hotkeys to ~/Library/Application Support/ShortcutManager/hotkeys.json.
struct CustomHotkeyStorage: Sendable {
    typealias SecureFileError = ShortcutManager.SecureFileError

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

    func load(quarantineOnCorruption: Bool = true) throws -> [CustomHotkey] {
        let data: Data
        do {
            data = try SecureFileIO.readDataNoFollow(at: fileURL)
        } catch let error as SecureFileError {
            throw StorageError.unreadable(fileURL, error)
        } catch {
            if Self.isFileNotFoundError(error) {
                return []
            }
            let quarantineURL = quarantineOnCorruption ? quarantineCorruptedFile() : nil
            if quarantineURL != nil {
                throw StorageError.corrupted(fileURL, quarantineURL: quarantineURL, error)
            }
            throw StorageError.unreadable(fileURL, error)
        }

        do {
            return try JSONDecoder().decode([CustomHotkey].self, from: data)
        } catch {
            let quarantineURL = quarantineOnCorruption ? quarantineCorruptedFile() : nil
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
        guard SecureFileIO.isRegularFileNoFollow(fileURL),
              (try? SecureFileIO.validateNoSymlinkComponents(at: fileURL)) != nil,
              let data = try? SecureFileIO.readDataNoFollow(at: fileURL) else {
            return nil
        }
        let candidate = SecureFileIO.uniqueTimestampedURL(
            in: fileURL.deletingLastPathComponent(),
            prefix: fileURL.lastPathComponent,
            extension: "corrupted"
        )
        do {
            try SecureFileIO.writeDataAtomically(data, to: candidate)
            return candidate
        } catch {
            return nil
        }
    }

    func save(_ hotkeys: [CustomHotkey]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(hotkeys)
        try SecureFileIO.writeDataAtomically(data, to: fileURL)
    }
}
