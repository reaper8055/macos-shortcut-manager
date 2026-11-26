import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

@MainActor
final class HotKeyCenterTests: XCTestCase {
    func testRejectsBareNonFunctionKeysAndUnsupportedFunctionModifier() {
        let bareLetter = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [])
        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(bareLetter, handler: {}), as: HotKeyCenter.RegistrationError.self, "invalidCombo") {
            if case .invalidCombo = $0 { return true }
            return false
        }

        let fnOnlyLetter = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.function])
        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(fnOnlyLetter, handler: {}), as: HotKeyCenter.RegistrationError.self, "invalidCombo") {
            if case .invalidCombo = $0 { return true }
            return false
        }

        let fnPlusCmdLetter = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command, .function])
        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(fnPlusCmdLetter, handler: {}), as: HotKeyCenter.RegistrationError.self, "unsupportedModifier") {
            if case .unsupportedModifier = $0 { return true }
            return false
        }
    }

    func testDetectsIntraAppDuplicateBeforeBlamingOtherApp() throws {
        let combo = KeyCombo(keyCode: UInt16(kVK_F19), modifiers: [.control, .option, .command])
        let token = try HotKeyCenter.shared.register(combo, handler: {})
        defer { HotKeyCenter.shared.unregister(token) }

        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(combo, handler: {}), as: HotKeyCenter.RegistrationError.self, "alreadyRegisteredInApp") {
            if case .alreadyRegisteredInApp = $0 { return true }
            return false
        }
    }

    func testRegistrationUnregisterAndUnregisterAllLifecycle() throws {
        defer { HotKeyCenter.shared.unregisterAll() }

        let combo1 = KeyCombo(keyCode: UInt16(kVK_F18), modifiers: [.control, .option, .command])
        let combo2 = KeyCombo(keyCode: UInt16(kVK_F19), modifiers: [.control, .option, .command])

        let token1 = try HotKeyCenter.shared.register(combo1, handler: {})
        let token2 = try HotKeyCenter.shared.register(combo2, handler: {})
        XCTAssertNotEqual(token1, token2)

        // NumericPad modifier is stripped before duplicate detection
        let combo1NumPad = KeyCombo(keyCode: UInt16(kVK_F18), modifiers: [.control, .option, .command, .numericPad])
        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(combo1NumPad, handler: {}), as: HotKeyCenter.RegistrationError.self, "alreadyRegisteredInApp") {
            if case .alreadyRegisteredInApp = $0 { return true }
            return false
        }

        // Unregistering token1 frees combo1 for re-registration while keeping combo2 registered
        HotKeyCenter.shared.unregister(token1)
        let reregisteredToken1 = try HotKeyCenter.shared.register(combo1, handler: {})
        XCTAssertNotEqual(reregisteredToken1, token2)
        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(combo2, handler: {}), as: HotKeyCenter.RegistrationError.self, "alreadyRegisteredInApp") {
            if case .alreadyRegisteredInApp = $0 { return true }
            return false
        }

        // unregisterAll clears all active registrations
        HotKeyCenter.shared.unregisterAll()
        let fresh1 = try HotKeyCenter.shared.register(combo1, handler: {})
        let fresh2 = try HotKeyCenter.shared.register(combo2, handler: {})
        XCTAssertNotEqual(fresh1, fresh2)
    }

    func testEscapeKeyValidationAndModifiedRegistration() throws {
        defer { HotKeyCenter.shared.unregisterAll() }

        let bareEscape = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [])
        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(bareEscape, handler: {}), as: HotKeyCenter.RegistrationError.self, "invalidCombo") {
            if case .invalidCombo = $0 { return true }
            return false
        }

        let shiftEscape = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.shift])
        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(shiftEscape, handler: {}), as: HotKeyCenter.RegistrationError.self, "invalidCombo") {
            if case .invalidCombo = $0 { return true }
            return false
        }

        let fnCmdEscape = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.command, .function])
        XCTAssertThrowsMatching(try HotKeyCenter.shared.register(fnCmdEscape, handler: {}), as: HotKeyCenter.RegistrationError.self, "unsupportedModifier") {
            if case .unsupportedModifier = $0 { return true }
            return false
        }

        let modifiedEscape = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.control, .option, .shift, .command])
        let token = try HotKeyCenter.shared.register(modifiedEscape, handler: {})
        XCTAssertNotEqual(token, 0)
        HotKeyCenter.shared.unregister(token)
    }
}
