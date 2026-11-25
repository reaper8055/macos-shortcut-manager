import Foundation
import os

enum PreferencesIOError: LocalizedError, Equatable {
    case synchronizeFailed(domain: String)

    var errorDescription: String? {
        switch self {
        case .synchronizeFailed(let domain):
            "Failed to synchronize preferences for \(domain)."
        }
    }
}

/// Abstraction over CFPreferences so providers can be unit-tested against an in-memory store.
protocol PreferencesBackend: AnyObject, Sendable {
    func value(forKey key: String, domain: String) -> Any?
    func setValue(_ value: Any?, forKey key: String, domain: String)
    func synchronize(domain: String) throws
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
        _ = CFPreferencesSynchronize(cfDomain(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesCopyValue(key as CFString, cfDomain(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    func setValue(_ value: Any?, forKey key: String, domain: String) {
        CFPreferencesSetValue(key as CFString, value.map { $0 as AnyObject }, cfDomain(domain),
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    func synchronize(domain: String) throws {
        guard CFPreferencesSynchronize(cfDomain(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw PreferencesIOError.synchronizeFailed(domain: domain)
        }
    }
}

/// In-memory backend used by unit tests. Never touches real preferences.
final class InMemoryPreferencesBackend: PreferencesBackend {
    private struct State {
        var storage: [String: [String: Any]]
        var synchronizeCount = 0
        var failingSynchronizeDomains: Set<String> = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ initial: [String: [String: Any]] = [:], failingSynchronizeDomains: Set<String> = []) {
        state = OSAllocatedUnfairLock(uncheckedState: State(storage: initial, failingSynchronizeDomains: failingSynchronizeDomains))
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

    func synchronize(domain: String) throws {
        let shouldFail = state.withLockUnchecked { state -> Bool in
            state.synchronizeCount += 1
            return state.failingSynchronizeDomains.contains(domain)
        }
        if shouldFail {
            throw PreferencesIOError.synchronizeFailed(domain: domain)
        }
    }

    func setFailingSynchronizeDomains(_ domains: Set<String>) {
        state.withLockUnchecked { $0.failingSynchronizeDomains = domains }
    }

    var synchronizeCount: Int { state.withLockUnchecked { $0.synchronizeCount } }
    var domains: [String] { state.withLockUnchecked { Array($0.storage.keys) } }
}
