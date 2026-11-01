import Foundation
import os

/// Abstraction over CFPreferences so providers can be unit-tested against an in-memory store.
protocol PreferencesBackend: AnyObject, Sendable {
    func value(forKey key: String, domain: String) -> Any?
    func setValue(_ value: Any?, forKey key: String, domain: String)
    @discardableResult func synchronize(domain: String) -> Bool
}

enum PreferenceDomains {
    /// Pseudo-domain name for "all applications" (kCFPreferencesAnyApplication / NSGlobalDomain).
    static let global = "NSGlobalDomain"
    static let symbolicHotKeys = "com.apple.symbolichotkeys"
    static let universalAccess = "com.apple.universalaccess"
}

/// Real backend: reads/writes the current user's preferences via cfprefsd.
final class CFPreferencesBackend: PreferencesBackend {
    static let shared = CFPreferencesBackend()

    private func cfDomain(_ domain: String) -> CFString {
        domain == PreferenceDomains.global ? kCFPreferencesAnyApplication : domain as CFString
    }

    func value(forKey key: String, domain: String) -> Any? {
        CFPreferencesCopyValue(key as CFString, cfDomain(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    func setValue(_ value: Any?, forKey key: String, domain: String) {
        CFPreferencesSetValue(key as CFString, value.map { $0 as AnyObject }, cfDomain(domain),
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    @discardableResult
    func synchronize(domain: String) -> Bool {
        CFPreferencesSynchronize(cfDomain(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

/// In-memory backend used by unit tests. Never touches real preferences.
final class InMemoryPreferencesBackend: PreferencesBackend {
    private struct State {
        var storage: [String: [String: Any]]
        var synchronizeCount = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ initial: [String: [String: Any]] = [:]) {
        state = OSAllocatedUnfairLock(uncheckedState: State(storage: initial))
    }

    func value(forKey key: String, domain: String) -> Any? {
        state.withLockUnchecked { $0.storage[domain]?[key] }
    }

    func setValue(_ value: Any?, forKey key: String, domain: String) {
        state.withLockUnchecked {
            var d = $0.storage[domain] ?? [:]
            d[key] = value
            $0.storage[domain] = d
        }
    }

    @discardableResult
    func synchronize(domain: String) -> Bool {
        state.withLockUnchecked { $0.synchronizeCount += 1 }
        return true
    }

    var synchronizeCount: Int { state.withLockUnchecked { $0.synchronizeCount } }
    var domains: [String] { state.withLockUnchecked { Array($0.storage.keys) } }
}
