import Carbon.HIToolbox
import Foundation
import XCTest
@testable import ShortcutManager

/// Manages an isolated temporary directory, restoring `0o700` permissions on cleanup so read-only test cases never leak undeletable paths.
final class TemporaryDirectory: @unchecked Sendable {
    let url: URL

    init(prefix: String = "ShortcutManagerTests", create: Bool = true) throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    func appendingPathComponent(_ component: String, isDirectory: Bool = false) -> URL {
        url.appendingPathComponent(component, isDirectory: isDirectory)
    }

    func cleanup() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        if let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) {
            for case let itemURL as URL in enumerator {
                let values = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { continue }
                if values?.isDirectory == true {
                    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: itemURL.path)
                }
            }
        }
        try? fm.removeItem(at: url)
    }

    deinit {
        cleanup()
    }
}

extension InMemoryPreferencesBackend {
    /// Baseline preferences fixture containing system #79 (⌃←) and global "Lock Screen" (⌘⎋).
    static func seededBaseline(failingSynchronizeDomains: Set<String> = []) -> InMemoryPreferencesBackend {
        InMemoryPreferencesBackend(
            [
                PreferenceDomains.symbolicHotKeys: [
                    SymbolicHotKeysProvider.key: [
                        "79": [
                            "enabled": true,
                            "value": ["type": "standard", "parameters": [65535, 123, 0x840000]] as [String: Any]
                        ] as [String: Any]
                    ]
                ],
                PreferenceDomains.global: [
                    AppMenuShortcutsProvider.key: ["Lock Screen": "@\u{238b}"]
                ],
                PreferenceDomains.universalAccess: [
                    AppMenuShortcutsProvider.customMenuAppsKey: [PreferenceDomains.global]
                ]
            ],
            failingSynchronizeDomains: failingSynchronizeDomains
        )
    }

    static func withSymbolicHotKeys(
        _ hotKeys: [String: Any],
        failingSynchronizeDomains: Set<String> = []
    ) -> InMemoryPreferencesBackend {
        InMemoryPreferencesBackend(
            [PreferenceDomains.symbolicHotKeys: [SymbolicHotKeysProvider.key: hotKeys]],
            failingSynchronizeDomains: failingSynchronizeDomains
        )
    }
}

extension ShortcutStore {
    /// Builds an isolated `ShortcutStore` backed by test storage and an in-memory preferences backend.
    @MainActor
    static func makeTestStore(
        in directory: URL,
        backend: PreferencesBackend = InMemoryPreferencesBackend(),
        storage: CustomHotkeyStorage? = nil,
        backupDirectory: URL? = nil,
        candidateDomains: @escaping @Sendable () -> [String] = { [] },
        liveHotkeys: Bool = false,
        hotKeyRegistry: (any HotKeyRegistering)? = nil,
        userDefaults: UserDefaults = .standard,
        activateSettings: @escaping @MainActor () async -> Bool = { true },
        onShutdown: (@MainActor () -> Void)? = nil
    ) -> ShortcutStore {
        ShortcutStore(
            backend: backend,
            storage: storage ?? CustomHotkeyStorage(fileURL: directory.appendingPathComponent("hotkeys.json")),
            backupDirectory: backupDirectory ?? directory.appendingPathComponent("Backups", isDirectory: true),
            candidateDomains: candidateDomains,
            liveHotkeys: liveHotkeys,
            hotKeyRegistry: hotKeyRegistry,
            userDefaults: userDefaults,
            activateSettings: activateSettings,
            onShutdown: onShutdown
        )
    }
}

/// Asserts that `expression` throws an error of type `E` satisfying `matches`.
func XCTAssertThrowsMatching<E: Error, T>(
    _ expression: @autoclosure () throws -> T,
    as errorType: E.Type = E.self,
    _ description: String = "matching expected error",
    file: StaticString = #filePath,
    line: UInt = #line,
    _ matches: (E) -> Bool = { _ in true }
) {
    do {
        _ = try expression()
        XCTFail("Expected \(E.self) (\(description)), but succeeded", file: file, line: line)
    } catch let error as E {
        XCTAssertTrue(matches(error), "Unexpected \(E.self) value \(error); expected \(description)", file: file, line: line)
    } catch {
        XCTFail("Expected \(E.self) (\(description)), got \(error)", file: file, line: line)
    }
}

/// Async variant of `XCTAssertThrowsMatching` inheriting the caller's actor isolation.
func XCTAssertThrowsMatchingAsync<E: Error, T>(
    as errorType: E.Type = E.self,
    _ description: String = "matching expected error",
    isolation: isolated (any Actor)? = #isolation,
    file: StaticString = #filePath,
    line: UInt = #line,
    operation: () async throws -> T,
    _ matches: (E) -> Bool = { _ in true }
) async {
    do {
        _ = try await operation()
        XCTFail("Expected \(E.self) (\(description)), but succeeded", file: file, line: line)
    } catch let error as E {
        XCTAssertTrue(matches(error), "Unexpected \(E.self) value \(error); expected \(description)", file: file, line: line)
    } catch {
        XCTFail("Expected \(E.self) (\(description)), got \(error)", file: file, line: line)
    }
}
