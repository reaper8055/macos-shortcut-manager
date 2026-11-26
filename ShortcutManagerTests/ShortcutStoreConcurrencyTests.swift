import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

@MainActor
final class ShortcutStoreConcurrencyTests: XCTestCase {
    private var tempDir: TemporaryDirectory!
    private var backend: InMemoryPreferencesBackend!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "ShortcutStoreConcurrencyTests")
        backend = InMemoryPreferencesBackend.seededBaseline()
    }

    override func tearDown() async throws {
        tempDir?.cleanup()
    }

    func testConcurrentAppMenuMutationsAreSerializedWithoutLosingEntries() async throws {
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            candidateDomains: { ["com.apple.TextEdit"] }
        )
        await store.reloadAll()

        async let r1: Void = store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
        )
        async let r2: Void = store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Export",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command])
        )
        _ = try await (r1, r2)

        XCTAssertFalse(store.isLoadingAppMenus)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Export"))
    }

    func testLatestApplySystemGenerationWinsOverStaleFailure() async throws {
        var activateCallIndex = 0
        var firstActivateStarted: CheckedContinuation<Void, Never>?
        var releaseFirstActivate: CheckedContinuation<Void, Never>?
        var secondActivateFinished: CheckedContinuation<Void, Never>?

        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            candidateDomains: { ["com.apple.TextEdit"] },
            activateSettings: {
                activateCallIndex += 1
                let callIndex = activateCallIndex
                if callIndex == 1 {
                    firstActivateStarted?.resume()
                    firstActivateStarted = nil
                    await withCheckedContinuation { continuation in
                        releaseFirstActivate = continuation
                    }
                    return false
                }
                if callIndex == 2 {
                    defer {
                        secondActivateFinished?.resume()
                        secondActivateFinished = nil
                    }
                    return true
                }
                return true
            }
        )
        await store.reloadAll()

        // Generation 1 enters activateSettings() and returns false;
        // Generation 2 supersedes it while generation 1 is in flight and returns true -> needsLogout must end false.
        await withCheckedContinuation { continuation in
            firstActivateStarted = continuation
            try? store.setSystemEnabled(id: 79, enabled: false)
        }
        store.needsLogout = true
        try store.setSystemEnabled(id: 79, enabled: true)
        await withCheckedContinuation { continuation in
            secondActivateFinished = continuation
            releaseFirstActivate?.resume()
            releaseFirstActivate = nil
        }

        XCTAssertEqual(activateCallIndex, 2)
        XCTAssertFalse(store.needsLogout)
    }
}
