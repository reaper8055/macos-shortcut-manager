import Foundation

/// Canonical validation for app menu preference domains and NSUserKeyEquivalents menu titles.
enum MenuShortcutValidator {
    static let pathSeparator = "\u{1b}"

    /// Bundle identifiers whose preference domains are gated behind macOS TCC prompts
    /// (e.g. `kTCCServiceMediaLibrary` for Apple Music) when queried via `cfprefsd`.
    static let tccProtectedDomains: Set<String> = [
        "com.apple.Music",
        "com.apple.iTunes",
        "com.apple.amp.mediasharingd",
        "com.apple.TV",
        "com.apple.podcasts",
        "com.apple.Photos"
    ]

    enum DomainError: Error, Equatable, Sendable {
        case empty
        case containsControlCharacters
        case protectedDomain(String)
    }

    enum MenuTitleError: Error, Equatable, Sendable {
        case empty
        case containsNewlines
        case containsControlCharacters
        case malformedNestedPath
    }

    static func isTCCProtectedDomain(_ domain: String) -> Bool {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        return tccProtectedDomains.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    static func isProtectedDomain(_ domain: String) -> Bool {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if trimmed.caseInsensitiveCompare(PreferenceDomains.universalAccess) == .orderedSame { return true }
        return isTCCProtectedDomain(trimmed)
    }

    /// Validates and returns a trimmed preference domain (non-empty, no control chars/newlines, not `universalaccess` or TCC-protected).
    @discardableResult
    static func validateDomain(_ domain: String) throws -> String {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.empty
        }
        guard domain.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }) else {
            throw DomainError.containsControlCharacters
        }
        guard !isProtectedDomain(trimmed) else {
            throw DomainError.protectedDomain(trimmed)
        }
        return trimmed
    }

    /// Validates and returns a trimmed menu title (non-empty, no newlines/control chars, valid ESC-separated nested path if nested).
    @discardableResult
    static func validateMenuTitle(_ title: String) throws -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MenuTitleError.empty
        }
        let esc = UnicodeScalar(0x1B)!
        let hasValidNestedEsc = trimmed.hasPrefix(pathSeparator)
        for scalar in title.unicodeScalars {
            if CharacterSet.newlines.contains(scalar) {
                throw MenuTitleError.containsNewlines
            }
            if CharacterSet.controlCharacters.contains(scalar) {
                guard scalar == esc && hasValidNestedEsc else {
                    throw MenuTitleError.containsControlCharacters
                }
            }
        }
        if hasValidNestedEsc {
            let parts = trimmed.split(separator: Character(pathSeparator), omittingEmptySubsequences: false)
            // First element before leading ESC is empty; remaining path components must be non-empty.
            guard parts.count >= 2,
                  parts.dropFirst().allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                throw MenuTitleError.malformedNestedPath
            }
        }
        return trimmed
    }
}
