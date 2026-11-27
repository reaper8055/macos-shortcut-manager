import XCTest
@testable import ShortcutManager

final class ProfileCodecTests: XCTestCase {
    private var tempDir: TemporaryDirectory!

    override func setUpWithError() throws {
        tempDir = try TemporaryDirectory(prefix: "ProfileCodecTests")
    }

    override func tearDownWithError() throws {
        tempDir?.cleanup()
    }

    func testRoundTripEncodeDecodeInMemoryAndFile() throws {
        let profile = ShortcutProfile(
            system: [.init(id: 79, name: "Move left a space", enabled: true, combo: KeyCombo(keyCode: 4, modifiers: [.control, .command]))],
            appMenus: [.init(domain: PreferenceDomains.global, menuTitle: "Lock Screen", keyEquivalent: "@\u{238b}")],
            custom: [CustomHotkey(name: "Terminal", combo: KeyCombo(keyCode: 17, modifiers: [.control, .option]), action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"))]
        )
        let data = try ProfileCodec.encode(profile)
        let decoded = try ProfileCodec.decode(data)
        XCTAssertEqual(decoded.system, profile.system)
        XCTAssertEqual(decoded.appMenus, profile.appMenus)
        XCTAssertEqual(decoded.custom, profile.custom)

        let fileURL = tempDir.appendingPathComponent("profile.json")
        try data.write(to: fileURL)
        let decodedFromFile = try ProfileCodec.decode(fileURL: fileURL)
        XCTAssertEqual(decodedFromFile.system, profile.system)
        XCTAssertEqual(decodedFromFile.appMenus, profile.appMenus)
        XCTAssertEqual(decodedFromFile.custom, profile.custom)
    }

    func testRejectsOversizedFileURL() throws {
        let oversizedURL = tempDir.appendingPathComponent("oversized.json")
        try Data(repeating: UInt8(ascii: " "), count: ProfileCodec.maxProfileBytes + 1).write(to: oversizedURL)
        XCTAssertThrowsMatching(try ProfileCodec.decode(fileURL: oversizedURL), as: ProfileCodec.CodecError.self, "fileTooLarge") {
            if case .fileTooLarge(let bytes, let maxBytes) = $0 {
                return bytes == ProfileCodec.maxProfileBytes + 1 && maxBytes == ProfileCodec.maxProfileBytes
            }
            return false
        }
    }

    func testRejectsOversizedPayload() {
        let oversized = Data(repeating: UInt8(ascii: " "), count: ProfileCodec.maxProfileBytes + 1)
        XCTAssertThrowsMatching(try ProfileCodec.decode(oversized), as: ProfileCodec.CodecError.self, "fileTooLarge") {
            if case .fileTooLarge(let bytes, let maxBytes) = $0 {
                return bytes == ProfileCodec.maxProfileBytes + 1 && maxBytes == ProfileCodec.maxProfileBytes
            }
            return false
        }
    }

    func testRejectsUnsupportedFutureVersion() {
        let futureJSON = """
        {
          "version": 999,
          "exportedAt": "2026-11-01T00:00:00Z"
        }
        """
        XCTAssertThrowsMatching(try ProfileCodec.decode(Data(futureJSON.utf8)), as: ProfileCodec.CodecError.self, "unsupportedVersion(999)") {
            if case .unsupportedVersion(let version) = $0 {
                return version == 999
            }
            return false
        }
    }

    func testEntryCountBoundaryAcceptsMaxAndRejectsOverLimit() throws {
        let atLimitItems = (0..<ProfileCodec.maxTotalEntries).map {
            ShortcutProfile.SystemItem(id: $0, name: nil, enabled: true, combo: nil)
        }
        let atLimitData = try ProfileCodec.encode(ShortcutProfile(system: atLimitItems))
        XCTAssertLessThanOrEqual(atLimitData.count, ProfileCodec.maxProfileBytes)
        let decodedAtLimit = try ProfileCodec.decode(atLimitData)
        XCTAssertEqual(decodedAtLimit.system?.count, ProfileCodec.maxTotalEntries)

        let overLimitProfile = ShortcutProfile(
            system: atLimitItems,
            appMenus: [.init(domain: "com.apple.Safari", menuTitle: "Reload", keyEquivalent: "@r")]
        )
        let overLimitData = try ProfileCodec.encode(overLimitProfile)
        XCTAssertThrowsMatching(try ProfileCodec.decode(overLimitData), as: ProfileCodec.CodecError.self, "tooManyEntries") {
            if case .tooManyEntries(let count, let maxCount) = $0 {
                return count == ProfileCodec.maxTotalEntries + 1 && maxCount == ProfileCodec.maxTotalEntries
            }
            return false
        }
    }

    func testDecodeFileURLRejectsSymlinksAndDirectories() throws {
        let profile = ShortcutProfile(
            appMenus: [.init(domain: "com.apple.Safari", menuTitle: "Reload", keyEquivalent: "@r")]
        )
        let realFile = tempDir.appendingPathComponent("real-profile.json")
        try ProfileCodec.encode(profile).write(to: realFile)

        let symlinkFile = tempDir.appendingPathComponent("symlink-profile.json")
        try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: realFile)
        XCTAssertThrowsMatching(try ProfileCodec.decode(fileURL: symlinkFile), as: ProfileCodec.CodecError.self, "unreadableFile")

        let dirURL = tempDir.appendingPathComponent("folder.json", isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        XCTAssertThrowsMatching(try ProfileCodec.decode(fileURL: dirURL), as: ProfileCodec.CodecError.self, "unreadableFile")
    }

    func testRejectsBidiScalarsInvalidDomainsAndInvalidCustomHotkeys() throws {
        // Bidi control scalars in domain, menu title, system name, custom hotkey name & command
        for bidiScalar in ["\u{202E}", "\u{2066}", "\u{200F}", "\u{061C}"] {
            let badTitle = ShortcutProfile(appMenus: [.init(domain: "com.apple.Safari", menuTitle: "Open\(bidiScalar)File", keyEquivalent: "@o")])
            XCTAssertThrowsMatching(try ProfileCodec.decode(ProfileCodec.encode(badTitle)), as: ProfileCodec.CodecError.self)

            let badDomain = ShortcutProfile(appMenus: [.init(domain: "com.apple\(bidiScalar).Safari", menuTitle: "Open", keyEquivalent: "@o")])
            XCTAssertThrowsMatching(try ProfileCodec.decode(ProfileCodec.encode(badDomain)), as: ProfileCodec.CodecError.self)

            let badSys = ShortcutProfile(system: [.init(id: 79, name: "Move\(bidiScalar)Space", enabled: true, combo: nil)])
            XCTAssertThrowsMatching(try ProfileCodec.decode(ProfileCodec.encode(badSys)), as: ProfileCodec.CodecError.self)

            let badCustom = ShortcutProfile(custom: [CustomHotkey(name: "Run\(bidiScalar)", combo: nil, action: HotkeyAction(kind: .shellScript, value: "echo ok"))])
            XCTAssertThrowsMatching(try ProfileCodec.decode(ProfileCodec.encode(badCustom)), as: ProfileCodec.CodecError.self)
        }

        // Tightened domain validation rejects path separators, traversal, embedded whitespace, and .plist suffixes
        for badDomain in [
            "com.apple/Safari",
            "com.apple\\Safari",
            "com.apple..Safari",
            "com.apple Safari",
            "com.apple.universalaccess.plist",
            "com.apple.Music.plist",
            "com.apple.Safari.plist"
        ] {
            let profile = ShortcutProfile(appMenus: [.init(domain: badDomain, menuTitle: "Open", keyEquivalent: "@o")])
            XCTAssertThrowsMatching(try ProfileCodec.decode(ProfileCodec.encode(profile)), as: ProfileCodec.CodecError.self)
        }

        // Invalid CustomHotkey fields (empty name/value, NUL/control chars, length cap)
        let invalidHotkeys = [
            CustomHotkey(name: "   ", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")),
            CustomHotkey(name: "Bad\0Name", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")),
            CustomHotkey(name: "Line\nName", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")),
            CustomHotkey(name: String(repeating: "a", count: CustomHotkey.maxNameLength + 1), combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")),
            CustomHotkey(name: "Empty Action", combo: nil, action: HotkeyAction(kind: .shellScript, value: "   \n ")),
            CustomHotkey(name: "NUL Script", combo: nil, action: HotkeyAction(kind: .shellScript, value: "echo\0hi")),
            CustomHotkey(name: "Newline App", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder\n"))
        ]
        for badHotkey in invalidHotkeys {
            let profile = ShortcutProfile(custom: [badHotkey])
            XCTAssertThrowsMatching(try ProfileCodec.decode(ProfileCodec.encode(profile)), as: ProfileCodec.CodecError.self, "invalidCustomHotkey")
        }

        // Multi-line shell script with newlines and tabs remains valid
        let multiline = CustomHotkey(
            name: "Valid Script",
            combo: nil,
            action: HotkeyAction(kind: .shellScript, value: "if true; then\n\techo ok\nfi")
        )
        let validData = try ProfileCodec.encode(ShortcutProfile(custom: [multiline]))
        XCTAssertEqual(try ProfileCodec.decode(validData).custom?.count, 1)

        // Unicode line separators / vertical tab / form feed and invalid bundle IDs are rejected
        for rejected in [
            CustomHotkey(name: "LS Script", combo: nil, action: HotkeyAction(kind: .shellScript, value: "echo a\u{2028}echo b")),
            CustomHotkey(name: "PS Script", combo: nil, action: HotkeyAction(kind: .appleScript, value: "beep\u{2029}beep")),
            CustomHotkey(name: "NEL Script", combo: nil, action: HotkeyAction(kind: .shellScript, value: "echo\u{0085}ok")),
            CustomHotkey(name: "Trailing LF URL", combo: nil, action: HotkeyAction(kind: .openURL, value: "https://example.com\n")),
            CustomHotkey(name: "Trailing LF Shortcut", combo: nil, action: HotkeyAction(kind: .runShortcut, value: "Daily\n")),
            CustomHotkey(name: "Slash App", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple/Terminal")),
            CustomHotkey(name: "DotDot App", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple..Terminal")),
            CustomHotkey(name: "Space App", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple Terminal"))
        ] {
            let profile = ShortcutProfile(custom: [rejected])
            XCTAssertThrowsMatching(try ProfileCodec.decode(ProfileCodec.encode(profile)), as: ProfileCodec.CodecError.self, "invalidCustomHotkey")
        }
    }

    func testGoldenV1JSONFixtureBackwardCompatibilityAndNoRiskFieldsPersisted() throws {
        let goldenV1JSON = """
        {
          "appMenus" : [
            {
              "domain" : "NSGlobalDomain",
              "keyEquivalent" : "@\\u238b",
              "menuTitle" : "Lock Screen"
            }
          ],
          "custom" : [
            {
              "action" : {
                "kind" : "launchApp",
                "value" : "com.apple.Terminal"
              },
              "combo" : {
                "keyCode" : 17,
                "modifiers" : 786432
              },
              "id" : "11111111-1111-1111-1111-111111111111",
              "isEnabled" : true,
              "name" : "Terminal"
            },
            {
              "action" : {
                "kind" : "shellScript",
                "value" : "echo hi"
              },
              "combo" : null,
              "id" : "22222222-2222-2222-2222-222222222222",
              "isEnabled" : true,
              "name" : "Echo"
            }
          ],
          "exportedAt" : "2026-11-01T12:00:00Z",
          "system" : [
            {
              "combo" : {
                "keyCode" : 49,
                "modifiers" : 524288
              },
              "enabled" : true,
              "id" : 64,
              "name" : "Spotlight"
            }
          ],
          "version" : 1
        }
        """

        let decoded = try ProfileCodec.decode(Data(goldenV1JSON.utf8))
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.system?.count, 1)
        XCTAssertEqual(decoded.appMenus?.count, 1)
        XCTAssertEqual(decoded.custom?.count, 2)

        let reencoded = try ProfileCodec.encode(decoded)
        let reencodedText = String(decoding: reencoded, as: UTF8.self)
        for forbiddenField in ["risk", "trust", "disabledByPolicy", "unreviewed", "scriptPolicy"] {
            XCTAssertFalse(reencodedText.contains(forbiddenField), "JSON schema v1 must not persist \(forbiddenField)")
        }
    }
}
