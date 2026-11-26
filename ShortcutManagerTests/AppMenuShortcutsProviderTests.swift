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

        try provider.remove(menuTitle: "\u{1b}File\u{1b}Export as PDF…", domain: "com.apple.TextEdit")
        XCTAssertTrue(provider.registeredDomains().isEmpty)
        XCTAssertTrue(provider.loadEntries(layout: layout, appName: { $0 }).isEmpty)
    }

    func testDefaultCandidateDomainsDoesNotIncludeTCCProtectedMediaApps() {
        let candidates = Set(AppMenuShortcutsProvider.defaultCandidateDomains())
        XCTAssertTrue(candidates.isDisjoint(with: AppMenuShortcutsProvider.tccProtectedDomains))
    }

    func testTCCProtectedDomainsAreIgnoredOnReadAndRejectedOnWrite() throws {
        let backend = InMemoryPreferencesBackend([
            "com.apple.Music": [AppMenuShortcutsProvider.key: ["Play": "@p"]],
            PreferenceDomains.universalAccess: [
                AppMenuShortcutsProvider.customMenuAppsKey: ["com.apple.Music", "com.apple.TextEdit"]
            ],
            "com.apple.TextEdit": [AppMenuShortcutsProvider.key: ["Zoom": "@z"]]
        ])
        let provider = AppMenuShortcutsProvider(backend: backend, candidateDomains: { ["com.apple.Music", "com.apple.Photos"] })
        let layout = KeyboardLayout.usANSI

        XCTAssertTrue(provider.shortcuts(in: "com.apple.Music").isEmpty)
        XCTAssertEqual(provider.domainsWithShortcuts(), ["com.apple.TextEdit"])
        XCTAssertEqual(provider.registeredDomains(), ["com.apple.TextEdit"])

        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.command])
        XCTAssertThrowsError(try provider.set(menuTitle: "Play", combo: combo, domain: "com.apple.Music", layout: layout))
        XCTAssertThrowsError(try provider.remove(menuTitle: "Play", domain: "com.apple.Music"))
        XCTAssertThrowsError(try provider.replace(domain: "com.apple.Photos", with: ["Edit": "@e"]))
        XCTAssertThrowsError(try provider.set(menuTitle: "Hack", combo: combo, domain: PreferenceDomains.universalAccess, layout: layout))
    }

    func testGlobalDomainSkipsUniversalAccessListEscapesAngleBracketsAndRejectsControlChars() throws {
        let backend = InMemoryPreferencesBackend()
        let provider = AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        let layout = KeyboardLayout.usANSI
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_L), modifiers: [.command])

        try provider.set(menuTitle: "Lock Screen", combo: combo, domain: PreferenceDomains.global, layout: layout)
        XCTAssertFalse(provider.registeredDomains().contains(PreferenceDomains.global))
        XCTAssertTrue(provider.domainsWithShortcuts().contains(PreferenceDomains.global))

        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("File>A\\>B", useFullPath: true), "\u{1b}File\u{1b}A>B")
        let editable = AppMenuShortcutsProvider.editablePath("\u{1b}File\u{1b}A>B")
        XCTAssertEqual(editable.text, "File>A\\>B")
        XCTAssertTrue(editable.isNested)
        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("A\\>B", useFullPath: true), "A>B")

        XCTAssertThrowsError(try provider.set(menuTitle: "Line1\nLine2", combo: combo, domain: PreferenceDomains.global, layout: layout))
        XCTAssertThrowsError(try provider.set(menuTitle: "Bell\u{07}", combo: combo, domain: PreferenceDomains.global, layout: layout))
        XCTAssertThrowsError(try provider.set(menuTitle: "Bad\u{1b}Path", combo: combo, domain: PreferenceDomains.global, layout: layout))

        // replace() enforces the exact same domain and title rules as set()
        XCTAssertThrowsError(try provider.replace(domain: "com.apple.Safari\n", with: ["Zoom": "@z"]))
        XCTAssertThrowsError(try provider.replace(domain: PreferenceDomains.global, with: ["Line1\nLine2": "@z"]))
        XCTAssertThrowsError(try provider.replace(domain: PreferenceDomains.global, with: ["   ": "@z"]))
        XCTAssertThrowsError(try provider.replace(domain: PreferenceDomains.global, with: ["\u{1b}File\u{1b}   ": "@z"]))
    }

    func testEditablePathAndParseUserInputNestedPaths() {
        let nested = "\u{1b}File\u{1b}Export as PDF…"
        XCTAssertEqual(AppMenuShortcutsProvider.editablePath(nested).text, "File>Export as PDF…")
        XCTAssertTrue(AppMenuShortcutsProvider.editablePath(nested).isNested)
        XCTAssertFalse(AppMenuShortcutsProvider.editablePath("Zoom").isNested)

        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("File > Export…", useFullPath: true), "\u{1b}File\u{1b}Export…")
        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("File > ", useFullPath: true), "")
        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("> Export…", useFullPath: true), "")
        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("File >   > Export…", useFullPath: true), "")
        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("> >", useFullPath: true), "")
    }

    func testValidationRejectsEmptyTitleAndUnencodableCombo() {
        let backend = InMemoryPreferencesBackend()
        let provider = AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        let layout = KeyboardLayout.usANSI

        let validCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command])
        XCTAssertThrowsMatching(
            try provider.set(menuTitle: "   ", combo: validCombo, domain: PreferenceDomains.global, layout: layout),
            as: AppMenuShortcutsProvider.ProviderError.self
        )

        let unencodable = KeyCombo(keyCode: UInt16(kVK_ANSI_KeypadClear), modifiers: [.command])
        XCTAssertThrowsMatching(
            try provider.set(menuTitle: "Clear", combo: unencodable, domain: PreferenceDomains.global, layout: layout),
            as: AppMenuShortcutsProvider.ProviderError.self
        )
    }
}
