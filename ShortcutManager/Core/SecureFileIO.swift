import Darwin
import Foundation

/// Errors raised when symlink-safe or regular-file invariants fail during file I/O.
enum SecureFileError: LocalizedError {
    case symlinkNotAllowed(URL)
    case notDirectory(URL)
    case notRegularFile(URL)
    case untrustedOwner(URL)
    case fileTooLarge(URL, bytes: Int, maxBytes: Int)

    var errorDescription: String? {
        switch self {
        case .symlinkNotAllowed(let url):
            "Refusing to follow symbolic link at \(url.path)."
        case .notDirectory(let url):
            "Expected a directory at \(url.path)."
        case .notRegularFile(let url):
            "Expected a regular file at \(url.path)."
        case .untrustedOwner(let url):
            "Refusing to read file not owned by the current user at \(url.path)."
        case .fileTooLarge(let url, let bytes, let maxBytes):
            "File at \(url.path) is too large (\(bytes) bytes; maximum allowed is \(maxBytes) bytes)."
        }
    }
}

/// Symlink-safe, owner-restricted POSIX file and directory I/O helpers.
enum SecureFileIO {
    private static func posixError(_ code: Int32 = errno) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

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
    static func validateNoSymlinkComponents(at url: URL) throws {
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

    /// Generates a collision-free timestamped URL in `directory` without following symlinks.
    static func uniqueTimestampedURL(
        in directory: URL,
        prefix: String = "",
        extension pathExtension: String? = nil,
        date: Date = Date()
    ) -> URL {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        let timestamp = formatter.string(from: date)
        let normalizedPrefix = prefix.isEmpty || prefix.hasSuffix(".") || prefix.hasSuffix("-") ? prefix : "\(prefix)."
        let normalizedExtension = pathExtension.flatMap { $0.isEmpty ? nil : ".\($0)" } ?? ""

        var candidate = directory.appendingPathComponent("\(normalizedPrefix)\(timestamp)\(normalizedExtension)")
        var n = 2
        while pathExistsNoFollow(candidate) {
            candidate = directory.appendingPathComponent("\(normalizedPrefix)\(timestamp)-\(n)\(normalizedExtension)")
            n += 1
        }
        return candidate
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
        try validateNoSymlinkComponents(at: dirURL)
        let existedBefore = pathExistsNoFollow(dirURL)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try validateNoSymlinkComponents(at: dirURL)

        let fd = Darwin.open(dirURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP { throw SecureFileError.symlinkNotAllowed(dirURL) }
            if err == ENOTDIR { throw SecureFileError.notDirectory(dirURL) }
            throw posixError(err)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        if Darwin.fstat(fd, &st) != 0 {
            throw posixError()
        }
        if !existedBefore {
            if (st.st_mode & 0o777) != 0o700, Darwin.fchmod(fd, 0o700) != 0 {
                throw posixError()
            }
        } else if (st.st_mode & 0o077) != 0 {
            if Darwin.fchmod(fd, (st.st_mode & 0o777) & ~0o077) != 0 {
                throw posixError()
            }
        }
    }

    static let defaultMaxReadBytes = 16 * 1024 * 1024

    static func readDataNoFollow(at fileURL: URL, maxBytes: Int = defaultMaxReadBytes) throws -> Data {
        try validateNoSymlinkComponents(at: fileURL)

        let cappedMaxBytes = max(0, maxBytes)
        let fd = Darwin.open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP { throw SecureFileError.symlinkNotAllowed(fileURL) }
            throw posixError(err)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        if Darwin.fstat(fd, &st) != 0 {
            throw posixError()
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw SecureFileError.notRegularFile(fileURL)
        }
        guard st.st_uid == geteuid() else {
            throw SecureFileError.untrustedOwner(fileURL)
        }
        if st.st_size > Int64(cappedMaxBytes) {
            let reportedBytes = st.st_size > Int64(Int.max) ? Int.max : Int(st.st_size)
            throw SecureFileError.fileTooLarge(fileURL, bytes: reportedBytes, maxBytes: cappedMaxBytes)
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress, ptr.count)
            }
            if count > 0 {
                if data.count + count > cappedMaxBytes {
                    throw SecureFileError.fileTooLarge(fileURL, bytes: data.count + count, maxBytes: cappedMaxBytes)
                }
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                throw posixError()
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
            throw posixError()
        }

        let tempURL = dirURL.appendingPathComponent(".\(targetURL.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP { throw SecureFileError.symlinkNotAllowed(tempURL) }
            throw posixError(err)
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
                throw posixError()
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
                        throw posixError()
                    }
                }
            }

            if Darwin.close(fd) != 0 {
                fdOpen = false
                throw posixError()
            }
            fdOpen = false

            if Darwin.rename(tempURL.path, targetURL.path) != 0 {
                throw posixError()
            }
            committed = true
        }
    }
}
