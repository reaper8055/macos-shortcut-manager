import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class KeyEventInterpreterTests: XCTestCase {
    func testRepeatEventsAreIgnoredRegardlessOfKey() {
        let interpreter = KeyEventInterpreter(requireModifier: false, allowFunctionModifier: true)
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Escape), modifiers: [], isRepeat: true)),
            .ignoreRepeat
        )
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Delete), modifiers: [], isRepeat: true)),
            .ignoreRepeat
        )
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command], isRepeat: true)),
            .ignoreRepeat
        )
    }

    func testBareEscapeCancelsWhileModifiedEscapeCaptures() {
        let interpreter = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: true)
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Escape), modifiers: [])),
            .cancel
        )
        let cmdEscape = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.command])
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Escape), modifiers: [.command])),
            .capture(cmdEscape)
        )
        let optEscape = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.option])
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Escape), modifiers: [.option])),
            .capture(optEscape)
        )
        let ctrlEscape = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.control])
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Escape), modifiers: [.control])),
            .capture(ctrlEscape)
        )
        let shiftCmdEscape = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.shift, .command])
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Escape), modifiers: [.shift, .command])),
            .capture(shiftCmdEscape)
        )
    }

    func testFunctionEscapeDoesNotCollapseToCancelWhenFunctionStripped() {
        let disallowedFnStrict = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: false)
        XCTAssertEqual(
            disallowedFnStrict.interpret(KeyEventInput(keyCode: UInt16(kVK_Escape), modifiers: [.function])),
            .invalid(KeyEventInterpreter.missingModifierMessage)
        )
        XCTAssertEqual(
            disallowedFnStrict.interpret(KeyEventInput(keyCode: UInt16(kVK_Delete), modifiers: [.function])),
            .invalid(KeyEventInterpreter.missingModifierMessage)
        )
        XCTAssertEqual(
            disallowedFnStrict.interpret(KeyEventInput(keyCode: UInt16(kVK_Tab), modifiers: [.function])),
            .invalid(KeyEventInterpreter.missingModifierMessage)
        )

        let allowedFn = KeyEventInterpreter(requireModifier: false, allowFunctionModifier: true)
        XCTAssertEqual(
            allowedFn.interpret(KeyEventInput(keyCode: UInt16(kVK_Escape), modifiers: [.function])),
            .capture(KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.function]))
        )
    }

    func testBareDeleteAndForwardDeleteClearWhileModifiedDeleteCaptures() {
        let interpreter = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: true)
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Delete), modifiers: [])),
            .clear
        )
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_ForwardDelete), modifiers: [])),
            .clear
        )
        let optDelete = KeyCombo(keyCode: UInt16(kVK_Delete), modifiers: [.option])
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Delete), modifiers: [.option])),
            .capture(optDelete)
        )
    }

    func testTabAndShiftTabAlwaysPassThroughAndBareReturnCancels() {
        for requireModifier in [false, true] {
            let interpreter = KeyEventInterpreter(requireModifier: requireModifier, allowFunctionModifier: true)
            XCTAssertEqual(
                interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Tab), modifiers: [])),
                .passThrough
            )
            XCTAssertEqual(
                interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Tab), modifiers: [.shift])),
                .passThrough
            )
            XCTAssertEqual(
                interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Return), modifiers: [])),
                .cancel
            )
            XCTAssertEqual(
                interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_KeypadEnter), modifiers: [])),
                .cancel
            )

            let cmdTab = KeyCombo(keyCode: UInt16(kVK_Tab), modifiers: [.command])
            XCTAssertEqual(
                interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Tab), modifiers: [.command])),
                .capture(cmdTab)
            )
            let cmdReturn = KeyCombo(keyCode: UInt16(kVK_Return), modifiers: [.command])
            XCTAssertEqual(
                interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Return), modifiers: [.command])),
                .capture(cmdReturn)
            )
            let optReturn = KeyCombo(keyCode: UInt16(kVK_Return), modifiers: [.option])
            XCTAssertEqual(
                interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_Return), modifiers: [.option])),
                .capture(optReturn)
            )
            let cmdKeypadEnter = KeyCombo(keyCode: UInt16(kVK_ANSI_KeypadEnter), modifiers: [.command])
            XCTAssertEqual(
                interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_KeypadEnter), modifiers: [.command])),
                .capture(cmdKeypadEnter)
            )
        }
    }

    func testModifierRequirementsAndFunctionKeyExceptions() {
        let strict = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: true)
        XCTAssertEqual(
            strict.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: [])),
            .invalid(KeyEventInterpreter.missingModifierMessage)
        )
        XCTAssertEqual(
            strict.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: [.shift])),
            .invalid(KeyEventInterpreter.missingModifierMessage)
        )
        XCTAssertEqual(
            strict.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: [.function])),
            .invalid(KeyEventInterpreter.missingModifierMessage)
        )

        let f5 = KeyCombo(keyCode: UInt16(kVK_F5), modifiers: [])
        XCTAssertEqual(
            strict.interpret(KeyEventInput(keyCode: UInt16(kVK_F5), modifiers: [])),
            .capture(f5)
        )

        let optional = KeyEventInterpreter(requireModifier: false, allowFunctionModifier: true)
        XCTAssertEqual(
            optional.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: [])),
            .capture(KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: []))
        )
    }

    func testAllowFunctionModifierStripsFunctionWhenDisabled() {
        let stripped = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: false)
        XCTAssertEqual(
            stripped.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .function])),
            .capture(KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command]))
        )

        let kept = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: true)
        XCTAssertEqual(
            kept.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .function])),
            .capture(KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .function]))
        )
    }

    func testCustomValidationClosureRejectsInvalidCombos() {
        let interpreter = KeyEventInterpreter(
            requireModifier: false,
            allowFunctionModifier: false,
            isValidCombo: { combo in
                combo.isEncodableForAppMenu(layout: KeyboardLayout.usANSI)
                    ? nil
                    : "Not encodable for app menu"
            }
        )

        let valid = KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.command])
        XCTAssertEqual(
            interpreter.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_P), modifiers: [.command])),
            .capture(valid)
        )

        let invalid = KeyEventInterpreter(
            requireModifier: false,
            allowFunctionModifier: false,
            isValidCombo: { _ in "Blocked combo" }
        )
        XCTAssertEqual(
            invalid.interpret(KeyEventInput(keyCode: UInt16(kVK_ANSI_P), modifiers: [.command])),
            .invalid("Blocked combo")
        )
    }

    @MainActor
    func testRecorderSessionTransitionsAndStoreState() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecorderSessionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ShortcutStore(
            backend: InMemoryPreferencesBackend(),
            storage: CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json")),
            backupDirectory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            candidateDomains: { [] },
            liveHotkeys: false,
            activateSettings: { true }
        )

        let session = RecorderSession()
        let interpreter = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: false)
        var committed: [KeyCombo?] = []
        var beepCount = 0

        session.start(store: store, interpreter: interpreter) { committed.append($0) }
        XCTAssertTrue(session.isRecording)
        XCTAssertTrue(store.isRecording)
        XCTAssertEqual(store.activeRecorderID, session.recorderID)

        // Repeat stays recording without committing
        XCTAssertTrue(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command], isRepeat: true),
            store: store,
            interpreter: interpreter,
            beep: { beepCount += 1 },
            onCommit: { committed.append($0) }
        ))
        XCTAssertTrue(session.isRecording)
        XCTAssertTrue(committed.isEmpty)

        // Invalid combo sets validationMessage, beeps, stays recording
        XCTAssertTrue(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: interpreter,
            beep: { beepCount += 1 },
            onCommit: { committed.append($0) }
        ))
        XCTAssertEqual(beepCount, 1)
        XCTAssertEqual(session.validationMessage, KeyEventInterpreter.missingModifierMessage)
        XCTAssertTrue(session.isRecording)
        XCTAssertTrue(committed.isEmpty)

        // Valid capture stops recording, clears validationMessage, commits combo
        let expected = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .option])
        XCTAssertTrue(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .option]),
            store: store,
            interpreter: interpreter,
            beep: { beepCount += 1 },
            onCommit: { committed.append($0) }
        ))
        XCTAssertFalse(session.isRecording)
        XCTAssertFalse(store.isRecording)
        XCTAssertNil(session.validationMessage)
        XCTAssertEqual(committed, [expected])

        // Pass-through returns false and stops recording without committing
        let optionalInterpreter = KeyEventInterpreter(requireModifier: false, allowFunctionModifier: false)
        session.start(store: store, interpreter: optionalInterpreter) { committed.append($0) }
        XCTAssertFalse(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_Tab), modifiers: []),
            store: store,
            interpreter: optionalInterpreter,
            beep: { beepCount += 1 },
            onCommit: { committed.append($0) }
        ))
        XCTAssertFalse(session.isRecording)
        XCTAssertEqual(committed.count, 1)

        // Clear commits nil and stops recording
        session.start(store: store, interpreter: optionalInterpreter) { committed.append($0) }
        XCTAssertTrue(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_Delete), modifiers: []),
            store: store,
            interpreter: optionalInterpreter,
            beep: { beepCount += 1 },
            onCommit: { committed.append($0) }
        ))
        XCTAssertFalse(session.isRecording)
        XCTAssertEqual(committed.count, 2)
        XCTAssertNil(committed[1])

        // Cancel clears validationMessage and stops recording
        session.start(store: store, interpreter: interpreter) { committed.append($0) }
        XCTAssertTrue(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: interpreter,
            beep: { beepCount += 1 },
            onCommit: { committed.append($0) }
        ))
        XCTAssertEqual(session.validationMessage, KeyEventInterpreter.missingModifierMessage)
        XCTAssertTrue(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_Return), modifiers: []),
            store: store,
            interpreter: interpreter,
            beep: { beepCount += 1 },
            onCommit: { committed.append($0) }
        ))
        XCTAssertFalse(session.isRecording)
        XCTAssertNil(session.validationMessage)
        XCTAssertEqual(committed.count, 2)

        // stop(store:) clears validationMessage
        session.start(store: store, interpreter: interpreter) { committed.append($0) }
        XCTAssertTrue(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: interpreter,
            beep: { beepCount += 1 },
            onCommit: { committed.append($0) }
        ))
        XCTAssertEqual(session.validationMessage, KeyEventInterpreter.missingModifierMessage)
        session.stop(store: store)
        XCTAssertFalse(session.isRecording)
        XCTAssertNil(session.validationMessage)
    }

    @MainActor
    func testCanonicalIDsValidationAndStoreRevisionFiltering() throws {
        let uuid = UUID()
        XCTAssertEqual(ShortcutEntry.id(forCustom: uuid), "custom.\(uuid.uuidString)")
        XCTAssertEqual(ShortcutEntry.id(forAppMenu: "com.apple.Safari", title: "Reload"), "menu.com.apple.Safari.Reload")

        XCTAssertFalse(HotkeyAction(kind: .shellScript, value: "   \n  ").isValidForSave)
        XCTAssertTrue(HotkeyAction(kind: .shellScript, value: "echo ok").isValidForSave)
        XCTAssertFalse(CustomHotkey(name: "  ", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")).isValidForSave)
        XCTAssertTrue(CustomHotkey(name: "Terminal", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")).isValidForSave)

        XCTAssertTrue(KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command]).isEncodableForAppMenu(layout: KeyboardLayout.usANSI))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoreFilterTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ShortcutStore(
            backend: InMemoryPreferencesBackend(),
            storage: CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json")),
            backupDirectory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            candidateDomains: { [] },
            liveHotkeys: false,
            activateSettings: { true }
        )
        let initialRevision = store.revision
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.command, .option])
        try store.addCustomHotkey(CustomHotkey(
            name: "Launch Terminal",
            combo: combo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"),
            isEnabled: true
        ))
        try store.addCustomHotkey(CustomHotkey(
            name: "Disabled Action",
            combo: combo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Safari"),
            isEnabled: false
        ))
        XCTAssertGreaterThan(store.revision, initialRevision)

        XCTAssertEqual(store.filteredEntries(scope: .custom, criteria: ShortcutFilterCriteria()).count, 2)
        XCTAssertEqual(store.filteredEntries(
            scope: .custom,
            criteria: ShortcutFilterCriteria(query: "Terminal", enabledFilter: .enabled)
        ).count, 1)
        XCTAssertEqual(store.filteredEntries(
            scope: .all,
            criteria: ShortcutFilterCriteria(comboFilter: combo)
        ).count, 2)
    }

    @MainActor
    func testRecorderSessionFocusPreservationAndWindowDidResignKey() throws {
        let tempDir = try TemporaryDirectory(prefix: "RecorderWindowTests")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let otherWindow = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        let button = NSButton(title: "Record", target: nil, action: nil)
        let textView = NSTextView(frame: NSRect(x: 0, y: 40, width: 200, height: 40))
        let anchorView = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        contentView.addSubview(button)
        contentView.addSubview(textView)
        contentView.addSubview(anchorView)
        window.contentView = contentView
        window.orderBack(nil)
        defer {
            window.orderOut(nil)
            otherWindow.orderOut(nil)
        }

        let session = RecorderSession()
        session.anchorBox.view = anchorView
        let interpreter = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: false)

        // 1. NSTextView first responder is resigned when recording starts
        XCTAssertTrue(window.makeFirstResponder(textView))
        XCTAssertTrue(window.firstResponder is NSTextView)
        session.start(store: store, interpreter: interpreter) { _ in }
        XCTAssertFalse(window.firstResponder is NSTextView)
        session.stop(store: store)

        // 2. Non-text responder (NSButton) is preserved so Tab/Shift-Tab key-view loop stays intact
        XCTAssertTrue(window.makeFirstResponder(button))
        session.start(store: store, interpreter: interpreter) { _ in }
        XCTAssertTrue(window.firstResponder === button)
        XCTAssertFalse(session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_Tab), modifiers: [.shift]),
            store: store,
            interpreter: interpreter,
            onCommit: { _ in }
        ))
        XCTAssertFalse(session.isRecording)
        XCTAssertTrue(window.firstResponder === button)

        // 3. Unrelated window resigning key does not stop recording; recorder window resigning key stops recording
        session.start(store: store, interpreter: interpreter) { _ in }
        XCTAssertTrue(session.isRecording)
        XCTAssertTrue(store.isRecording)

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: otherWindow)
        XCTAssertTrue(session.isRecording)
        XCTAssertTrue(store.isRecording)

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(session.isRecording)
        XCTAssertFalse(store.isRecording)
    }
}
