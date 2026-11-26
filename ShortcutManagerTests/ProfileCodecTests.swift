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
}
