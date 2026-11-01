import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class AppMenuShortcutsProviderTests: XCTestCase {
    func testAddUpdateAndRemoveUpdatesUniversalAccessDomainList() throws {
        let backend = InMemoryPreferencesBackend()
        let provider = AppMenuShortcutsProvider(backend: backend, candidateDomains: { ["com.apple.TextEdit"] })
        let layout = KeyboardLayout.usANSI

        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command, .shift])
        try provider.set(menuTitle: "\u{1b}File\u{1b}Export as PDF…", combo: combo, domain: "com.apple.TextEdit", layout: layout)

        XCTAssertEqual(provider.registeredDomains(), ["com.apple.TextEdit"])
        let entries = provider.loadEntries(layout: layout, appName: { $0 })
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.title, "File ▸ Export as PDF…")
        XCTAssertEqual(entries.first?.combo, combo)

        provider.remove(menuTitle: "\u{1b}File\u{1b}Export as PDF…", domain: "com.apple.TextEdit")
        XCTAssertTrue(provider.registeredDomains().isEmpty)
        XCTAssertTrue(provider.loadEntries(layout: layout, appName: { $0 }).isEmpty)
    }

    func testDefaultCandidateDomainsDoesNotIncludeTCCProtectedMediaApps() {
        let candidates = Set(AppMenuShortcutsProvider.defaultCandidateDomains())
        XCTAssertTrue(candidates.isDisjoint(with: AppMenuShortcutsProvider.tccProtectedDomains))
    }
}
