import Darwin
import Foundation

/// Persists custom hotkeys to ~/Library/Application Support/ShortcutManager/hotkeys.json.
struct CustomHotkeyStorage: Sendable {
    let fileURL: URL

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShortcutManager", isDirectory: true)
    }

    static let `default` = CustomHotkeyStorage(fileURL: defaultDirectory.appendingPathComponent("hotkeys.json"))

    enum SecureFileError: LocalizedError {
        case symlinkNotAllowed(URL)
        case notDirectory(URL)
        case notRegularFile(URL)

        var errorDescription: String? {
            switch self {
            case .symlinkNotAllowed(let url):
                "Refusing to follow symbolic link at \(url.path)."
            case .notDirectory(let url):
                "Expected a directory at \(url.path)."
            case .notRegularFile(let url):
                "Expected a regular file at \(url.path)."
            }
        }
    }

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
            data = try Self.readDataNoFollow(at: fileURL)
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
        guard Self.isRegularFileNoFollow(fileURL),
              (try? Self.validateNoSymlinks(at: fileURL)) != nil,
              let data = try? Self.readDataNoFollow(at: fileURL) else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        let timestamp = formatter.string(from: Date())
        let dir = fileURL.deletingLastPathComponent()
        var candidate = dir.appendingPathComponent("\(fileURL.lastPathComponent).\(timestamp).corrupted")
        var n = 2
        while Self.pathExistsNoFollow(candidate) {
            candidate = dir.appendingPathComponent("\(fileURL.lastPathComponent).\(timestamp)-\(n).corrupted")
            n += 1
        }
        do {
            try Self.writeDataAtomically(data, to: candidate)
            return candidate
        } catch {
            return nil
        }
    }

    func save(_ hotkeys: [CustomHotkey]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(hotkeys)
        try Self.writeDataAtomically(data, to: fileURL)
    }

    // MARK: - Symlink-safe POSIX I/O

    static func pathExistsNoFollow(_ url: URL) -> Bool {
        var st = stat()
        return Darwin.lstat(url.path, &st) == 0
    }

    static func isRegularDirectoryNoFollow(_ url: URL) -> Bool {
        var st = stat()
        return Darwin.lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    static func isRegularFileNoFollow(_ url: URL) -> Bool {
        var st = stat()
        return Darwin.lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    /// Rejects symbolic links along `url` (allowing only macOS top-level `/var`, `/tmp`, `/etc` -> `private/*`).
    static func validateNoSymlinks(at url: URL) throws {
        let components = url.standardizedFileURL.pathComponents
        guard components.first == "/" else { return }

        var current = ""
        for (index, component) in components.enumerated() where index > 0 {
            if component == "/" { continue }
            current += "/" + component

            var st = stat()
            if Darwin.lstat(current, &st) != 0 {
                // Suffix does not exist yet (or cannot be traversed); stop walking.
                break
            }
            if (st.st_mode & S_IFMT) == S_IFLNK {
                if index == 1 && ["var", "tmp", "etc"].contains(component),
                   readlinkTarget(atPath: current) == "private/\(component)" {
                    continue
                }
                throw SecureFileError.symlinkNotAllowed(URL(fileURLWithPath: current))
            }
        }
    }

    private static func readlinkTarget(atPath path: String) -> String? {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let len = Darwin.readlink(path, &buf, Int(PATH_MAX))
        guard len > 0 else { return nil }
        buf[len] = 0
        let bytes = buf.prefix(len).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func ensureSecureDirectory(at dirURL: URL) throws {
        try validateNoSymlinks(at: dirURL)
        let existedBefore = pathExistsNoFollow(dirURL)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try validateNoSymlinks(at: dirURL)

        let fd = Darwin.open(dirURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP { throw SecureFileError.symlinkNotAllowed(dirURL) }
            if err == ENOTDIR { throw SecureFileError.notDirectory(dirURL) }
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        if Darwin.fstat(fd, &st) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        if !existedBefore {
            if (st.st_mode & 0o777) != 0o700, Darwin.fchmod(fd, 0o700) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else if (st.st_mode & 0o077) != 0 {
            if Darwin.fchmod(fd, (st.st_mode & 0o777) & ~0o077) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    static func readDataNoFollow(at fileURL: URL) throws -> Data {
        try validateNoSymlinks(at: fileURL)

        let fd = Darwin.open(fileURL.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP { throw SecureFileError.symlinkNotAllowed(fileURL) }
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        if Darwin.fstat(fd, &st) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw SecureFileError.notRegularFile(fileURL)
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress, ptr.count)
            }
            if count > 0 {
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        return data
    }

    static func writeDataAtomically(_ data: Data, to targetURL: URL) throws {
        let dirURL = targetURL.deletingLastPathComponent()
        try ensureSecureDirectory(at: dirURL)

        var st = stat()
        if Darwin.lstat(targetURL.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                throw SecureFileError.symlinkNotAllowed(targetURL)
            }
            if (st.st_mode & S_IFMT) != S_IFREG {
                throw SecureFileError.notRegularFile(targetURL)
            }
        } else if errno != ENOENT {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        let tempURL = dirURL.appendingPathComponent(".\(targetURL.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP { throw SecureFileError.symlinkNotAllowed(tempURL) }
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }

        var committed = false
        defer {
            if !committed {
                _ = Darwin.unlink(tempURL.path)
            }
        }

        do {
            var fdOpen = true
            defer {
                if fdOpen { _ = Darwin.close(fd) }
            }

            if Darwin.fchmod(fd, 0o600) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }

            try data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                var offset = 0
                while offset < rawBuffer.count {
                    let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                    if written > 0 {
                        offset += written
                    } else if written < 0 && errno == EINTR {
                        continue
                    } else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                }
            }

            if Darwin.close(fd) != 0 {
                fdOpen = false
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            fdOpen = false

            if Darwin.rename(tempURL.path, targetURL.path) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            committed = true
        }
    }

    static func entry(for hotkey: CustomHotkey) -> ShortcutEntry {
        ShortcutEntry(source: .custom(hotkey.id), title: hotkey.name, category: "Custom Hotkeys",
                      combo: hotkey.combo, isEnabled: hotkey.isEnabled)
    }
}
