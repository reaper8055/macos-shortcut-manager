import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class SymbolicHotKeysProviderTests: XCTestCase {
    func testParsesRealMacFixtureAndHandlesReadOnlyTypes() {
        let fixture: [String: Any] = [
            "79": [
                "enabled": true,
                "value": [
                    "type": "standard",
                    "parameters": [104, 4, 1179648] // ⇧⌘H (0x100000 | 0x020000)
                ] as [String: Any]
            ] as [String: Any],
            "176": [
                "enabled": false,
                "value": ["type": "SAE1.0"]
            ] as [String: Any],
            "164": [
                "enabled": false,
                "value": [
                    "type": "standard",
                    "parameters": [65535, 65535, 0]
                ] as [String: Any]
            ] as [String: Any]
        ]

        let backend = InMemoryPreferencesBackend.withSymbolicHotKeys(fixture)
        let provider = SymbolicHotKeysProvider(backend: backend)
        let entries = provider.loadEntries()

        let moveLeft = entries.first { $0.source == .system(id: 79) }
        XCTAssertNotNil(moveLeft)
        XCTAssertEqual(moveLeft?.isCustomized, true)
        XCTAssertEqual(moveLeft?.isEnabled, true)
        XCTAssertEqual(moveLeft?.combo, KeyCombo(keyCode: UInt16(kVK_ANSI_H), modifiers: [.shift, .command]))

        let sae = entries.first { $0.source == .system(id: 176) }
        XCTAssertEqual(sae?.isReadOnly, true)
        XCTAssertNil(sae?.combo)

        let noKey = entries.first { $0.source == .system(id: 164) }
        XCTAssertEqual(noKey?.isReadOnly, false)
        XCTAssertNil(noKey?.combo)
    }

    func testSetToggleAndResetToDefault() throws {
        let backend = InMemoryPreferencesBackend()
        let provider = SymbolicHotKeysProvider(backend: backend)
        let layout = KeyboardLayout.usANSI

        let newCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_L), modifiers: [.control, .option])
        try provider.setShortcut(id: 79, combo: newCombo, enabled: true, layout: layout)

        var entry = provider.loadEntries().first { $0.source == .system(id: 79) }!
        XCTAssertEqual(entry.combo, newCombo)
        XCTAssertTrue(entry.isCustomized)
        XCTAssertTrue(entry.isEnabled)

        try provider.setEnabled(id: 79, enabled: false)
        entry = provider.loadEntries().first { $0.source == .system(id: 79) }!
        XCTAssertFalse(entry.isEnabled)
        XCTAssertEqual(entry.combo, newCombo)

        try provider.resetToDefault(id: 79)
        entry = provider.loadEntries().first { $0.source == .system(id: 79) }!
        XCTAssertFalse(entry.isCustomized)
        XCTAssertEqual(entry.combo, entry.defaultCombo)
    }

    func testSetEnabledPreservesMissingValueForUncataloguedID() throws {
        let backend = InMemoryPreferencesBackend()
        let provider = SymbolicHotKeysProvider(backend: backend)

        try provider.setEnabled(id: 99999, enabled: true)

        let rawItem = try XCTUnwrap(provider.rawHotKeys()["99999"] as? [String: Any])
        XCTAssertEqual(rawItem["enabled"] as? Bool, true)
        XCTAssertNil(rawItem["value"])
    }

    func testMalformedPlistResilience() {
        let malformed: [String: Any] = [
            "notAnIntKey": "ignored",
            "64": "notADictionary",
            "65": ["enabled": "notABool", "value": ["type": "standard", "parameters": ["bad"]]],
            "79": ["enabled": true, "value": ["type": "standard", "parameters": [65535, -99, 0]]]
        ]
        let backend = InMemoryPreferencesBackend.withSymbolicHotKeys(malformed)
        let entries = SymbolicHotKeysProvider(backend: backend).loadEntries()
        XCTAssertFalse(entries.isEmpty)
        XCTAssertNil(entries.first { $0.source == .system(id: 79) }?.combo)
    }
}
