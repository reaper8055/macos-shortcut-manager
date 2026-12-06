import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ShortcutManager

/// Forms, sheets, banners and footer layout geometry.
@MainActor
final class FormsAndSheetsLayoutTests: XCTestCase, UILayoutTestHarness {
    func testBackupInspectorAndDiffSheetsFitMinimumBounds() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutBackupSheets")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()
        try await store.createBackup(reason: "Inspector layout baseline")
        let snapshot = try XCTUnwrap(store.backups.first)

        let (inspectorWindow, _) = hostInWindow(
            BackupInspectorSheet(backup: snapshot, onCompare: { _ in }, onRestore: { _ in })
                .environment(store),
            size: NSSize(width: 620, height: 460)
        )
        defer { inspectorWindow.orderOut(nil) }
        XCTAssertGreaterThanOrEqual(inspectorWindow.minSize.width, 620)
        XCTAssertGreaterThanOrEqual(inspectorWindow.minSize.height, 460)

        let inspectorButtons = buttonBoundsFrames(in: inspectorWindow.contentView)
            .filter { $0.minY >= 390 }
            .sorted { $0.minX < $1.minX }
        XCTAssertEqual(inspectorButtons.count, 3)
        for (frame, title) in zip(inspectorButtons, ["Compare…", "Restore…", "Done"]) {
            XCTAssertGreaterThanOrEqual(frame.width, textWidth(title) + 16)
        }
        XCTAssertLessThanOrEqual(inspectorButtons[2].maxX, 620)

        let (diffWindow, _) = hostInWindow(
            BackupDiffSheet(initialBaselineID: snapshot.id, initialTarget: .currentLive)
                .environment(store),
            size: NSSize(width: 640, height: 460)
        )
        defer { diffWindow.orderOut(nil) }
        XCTAssertGreaterThanOrEqual(diffWindow.minSize.width, 640)
        XCTAssertGreaterThanOrEqual(diffWindow.minSize.height, 460)

        let diffDoneButton = try XCTUnwrap(
            buttonBoundsFrames(in: diffWindow.contentView).max(by: { $0.minY < $1.minY })
        )
        XCTAssertGreaterThanOrEqual(diffDoneButton.width, textWidth("Done") + 16)
        XCTAssertLessThanOrEqual(diffDoneButton.maxX, 640)
    }

    func testImportProfileAndCreationSheetsFitMinimumBounds() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutSheets")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let profileURL = tempDir.appendingPathComponent("profile.json")
        let sampleProfile = ShortcutProfile(
            system: [],
            appMenus: [
                ShortcutProfile.AppMenuItem(
                    domain: "com.apple.Safari",
                    menuTitle: "Show Web Inspector",
                    keyEquivalent: "~@i"
                )
            ],
            custom: []
        )
        try ProfileCodec.encode(sampleProfile).write(to: profileURL)

        let (importWindow, _) = hostInWindow(
            ImportProfileSheet(fileURL: profileURL)
                .environment(store),
            size: NSSize(width: 660, height: 480)
        )
        defer { importWindow.orderOut(nil) }

        XCTAssertLessThanOrEqual(importWindow.minSize.width, 660)
        XCTAssertLessThanOrEqual(importWindow.minSize.height, 480)

        let customSheetHost = NSHostingView(
            rootView: NewCustomHotkeySheet()
                .environment(store)
                .environment(UIState())
        )
        XCTAssertLessThanOrEqual(customSheetHost.fittingSize.height, 540)

        let appMenuSheetHost = NSHostingView(
            rootView: NewAppMenuShortcutSheet(initialDomain: nil)
                .environment(store)
                .environment(UIState())
        )
        XCTAssertLessThanOrEqual(appMenuSheetHost.fittingSize.height, 540)
    }

    func testNarrowMultiLineBannersAndFormLabelsWrapWithoutClipping() async throws {
        let longMessage = "This is a long warning banner message describing an action that could not be completed automatically."
        let longRecovery = "Please review your settings and try again after quitting any background helper processes."
        let narrowBannerHost = NSHostingView(
            rootView: StatusBanner(
                severity: .warning,
                message: longMessage,
                recovery: longRecovery,
                actionTitle: "Retry",
                action: {}
            )
            .frame(width: 280)
        )
        let bannerSize = narrowBannerHost.fittingSize
        XCTAssertLessThanOrEqual(bannerSize.width, 281)
        XCTAssertGreaterThan(bannerSize.height, 60, "StatusBanner message and recovery must wrap across multiple lines at 280pt")

        let importBannerHost = NSHostingView(
            rootView: ImportWarningsBanner(
                hasBlockedItems: true,
                hasExecutableScripts: true,
                hasLocalFiles: true,
                hasMultiLineScripts: true,
                hasCollisions: true,
                hasOtherSkippedItems: true,
                hasEnabledGuardedActions: true,
                isInspectorExpanded: false,
                scriptPolicy: .constant(.disableGuarded)
            )
            .frame(width: 340)
        )
        let importBannerSize = importBannerHost.fittingSize
        XCTAssertLessThanOrEqual(importBannerSize.width, 341)
        XCTAssertGreaterThan(importBannerSize.height, 220, "ImportWarningsBanner labels must wrap vertically at 340pt")

        let tempDir = try TemporaryDirectory(prefix: "UILayoutFormWrap")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let invalidURLHotkey = CustomHotkey(
            name: "Blocked URL",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "/Applications/Safari.app")
        )
        let formHost = NSHostingView(
            rootView: CustomHotkeyFormFields(
                hotkey: .constant(invalidURLHotkey),
                excludingEntryID: nil,
                shortcutsList: []
            )
            .environment(store)
            .frame(width: 340)
        )
        let formSize = formHost.fittingSize
        XCTAssertLessThanOrEqual(formSize.width, 341)
        XCTAssertGreaterThan(formSize.height, 220)
    }

    func testRecorderButtonDoesNotShiftInsideGroupedFormsDuringDynamicStates() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutRecorderStability")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let strictInterpreter = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: false)

        // 1. SystemShortcutDetailView at 360pt width: idle -> recording (reserved hint) -> validation error -> conflict warning
        let systemEntry = try XCTUnwrap(store.entry(id: ShortcutEntry.id(forSystem: 79)))
        let sysSession = RecorderSession()
        let (sysWindow, _) = hostInWindow(
            SystemShortcutDetailView(entry: systemEntry, recorderSession: sysSession)
                .environment(store),
            size: NSSize(width: 360, height: 560),
            sizingOptions: []
        )
        defer { sysWindow.orderOut(nil) }

        let sysInitialFrame = try recorderButtonFrame(in: sysWindow.contentView)
        let sysSizeBefore = sysWindow.contentView?.fittingSize ?? .zero

        // Start recording -> reserved hint appears in ShortcutRecorderFeedbackView below LabeledContent
        sysSession.start(store: store, interpreter: strictInterpreter) { _ in }
        pumpRunLoop()
        XCTAssertTrue(sysSession.isRecording)
        let sysRecordingFrame = try recorderButtonFrame(in: sysWindow.contentView)
        XCTAssertEqual(sysRecordingFrame.minX, sysInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(sysRecordingFrame.minY, sysInitialFrame.minY, accuracy: 0.5)
        XCTAssertEqual(sysRecordingFrame.width, sysInitialFrame.width, accuracy: 0.5)

        // Trigger validation error (bare 'a' while strict modifier required)
        _ = sysSession.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: strictInterpreter,
            beep: {},
            onCommit: { _ in }
        )
        pumpRunLoop()
        XCTAssertNotNil(sysSession.validationMessage)
        let sysInvalidFrame = try recorderButtonFrame(in: sysWindow.contentView)
        XCTAssertEqual(sysInvalidFrame.minX, sysInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(sysInvalidFrame.minY, sysInitialFrame.minY, accuracy: 0.5)
        XCTAssertEqual(sysInvalidFrame.width, sysInitialFrame.width, accuracy: 0.5)

        // Stop recording and add a conflicting custom hotkey on systemEntry's combo
        sysSession.stop(store: store)
        pumpRunLoop()
        if let combo = systemEntry.combo {
            try store.addCustomHotkey(CustomHotkey(
                name: "Conflicting Action",
                combo: combo,
                action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
            ))
            pumpRunLoop()
            let sysConflictFrame = try recorderButtonFrame(in: sysWindow.contentView)
            XCTAssertEqual(sysConflictFrame.minX, sysInitialFrame.minX, accuracy: 0.5)
            XCTAssertEqual(sysConflictFrame.minY, sysInitialFrame.minY, accuracy: 0.5)
            XCTAssertEqual(sysConflictFrame.width, sysInitialFrame.width, accuracy: 0.5)
        }
        _ = sysSizeBefore

        // 2. CustomHotkeyFormFields inside grouped Form at 360pt width:
        //    empty combo warning -> recording -> validation error -> conflict warning
        let conflictCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])
        try store.addCustomHotkey(CustomHotkey(
            name: "Existing Conflict",
            combo: conflictCombo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        ))
        final class CustomBox {
            var value = CustomHotkey(
                name: "Draft",
                combo: nil,
                action: HotkeyAction(kind: .openURL, value: "https://example.com")
            )
        }
        let customBox = CustomBox()
        let customBinding = Binding(get: { customBox.value }, set: { customBox.value = $0 })
        let customSession = RecorderSession()
        let (customWindow, customController) = hostInWindow(
            CustomHotkeyFormFields(
                hotkey: customBinding,
                excludingEntryID: nil,
                shortcutsList: [],
                recorderSession: customSession
            )
            .environment(store),
            size: NSSize(width: 360, height: 520),
            sizingOptions: []
        )
        defer { customWindow.orderOut(nil) }

        let customInitialFrame = try recorderButtonFrame(in: customWindow.contentView)
        customSession.start(store: store, interpreter: strictInterpreter) { _ in }
        pumpRunLoop()
        let customRecordingFrame = try recorderButtonFrame(in: customWindow.contentView)
        XCTAssertEqual(customRecordingFrame.minX, customInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(customRecordingFrame.minY, customInitialFrame.minY, accuracy: 0.5)

        _ = customSession.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: strictInterpreter,
            beep: {},
            onCommit: { _ in }
        )
        pumpRunLoop()
        let customInvalidFrame = try recorderButtonFrame(in: customWindow.contentView)
        XCTAssertEqual(customInvalidFrame.minX, customInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(customInvalidFrame.minY, customInitialFrame.minY, accuracy: 0.5)

        customSession.stop(store: store)
        customBox.value.combo = conflictCombo
        customController.rootView = CustomHotkeyFormFields(
            hotkey: customBinding,
            excludingEntryID: nil,
            shortcutsList: [],
            recorderSession: customSession
        )
        .environment(store)
        pumpRunLoop()
        let customConflictFrame = try recorderButtonFrame(in: customWindow.contentView)
        XCTAssertEqual(customConflictFrame.minX, customInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(customConflictFrame.minY, customInitialFrame.minY, accuracy: 0.5)

        // 3. AppMenuShortcutFormFields at 360pt width: recording + titleError + validation error + conflict
        final class AppMenuBox {
            var domain = PreferenceDomains.global
            var title = "File > "
            var fullPath = true
            var combo: KeyCombo? = nil
        }
        let menuBox = AppMenuBox()
        let menuSession = RecorderSession()
        let menuBinding = AppMenuShortcutFormFields(
            domain: Binding(get: { menuBox.domain }, set: { menuBox.domain = $0 }),
            menuTitle: Binding(get: { menuBox.title }, set: { menuBox.title = $0 }),
            useFullPath: Binding(get: { menuBox.fullPath }, set: { menuBox.fullPath = $0 }),
            combo: Binding(get: { menuBox.combo }, set: { menuBox.combo = $0 }),
            excludingEntryID: nil,
            recorderSession: menuSession,
            onPickFromRunningApp: {}
        )
        let (menuWindow, _) = hostInWindow(
            menuBinding.environment(store),
            size: NSSize(width: 360, height: 460),
            sizingOptions: []
        )
        defer { menuWindow.orderOut(nil) }

        let menuInitialFrame = try recorderButtonFrame(in: menuWindow.contentView)
        menuSession.start(store: store, interpreter: strictInterpreter) { _ in }
        pumpRunLoop()
        let menuRecordingFrame = try recorderButtonFrame(in: menuWindow.contentView)
        XCTAssertEqual(menuRecordingFrame.minX, menuInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(menuRecordingFrame.minY, menuInitialFrame.minY, accuracy: 0.5)
        menuSession.stop(store: store)
        pumpRunLoop()
    }

    func testStatusBannerAlignmentAndSheetBottomPadding() async throws {
        // 1. Single-line StatusBanner alignment at 520pt width
        let (singleWindow, _) = hostInWindow(
            StatusBanner(
                severity: .warning,
                message: "Custom hotkeys are paused.",
                actionTitle: "Resume",
                action: {}
            )
            .frame(width: 520),
            size: NSSize(width: 520, height: 48),
            styleMask: [.borderless],
            sizingOptions: [.intrinsicContentSize]
        )
        defer { singleWindow.orderOut(nil) }

        let singleContentHeight = singleWindow.contentView?.frame.height ?? 0
        let singleButtonFrame = try XCTUnwrap(focusRingFrames(in: singleWindow.contentView).first)
        XCTAssertEqual(singleButtonFrame.midY, singleContentHeight / 2.0, accuracy: 3.0)
        XCTAssertGreaterThanOrEqual(singleButtonFrame.width, textWidth("Resume") + 10)

        // 2. Multi-line StatusBanner at 280pt width keeps action button aligned near top line
        let (multiWindow, _) = hostInWindow(
            StatusBanner(
                severity: .warning,
                message: "This is a long warning banner message describing an action that could not be completed automatically.",
                recovery: "Please review your settings and try again later.",
                actionTitle: "Retry",
                action: {}
            )
            .frame(width: 280),
            size: NSSize(width: 280, height: 120),
            styleMask: [.borderless],
            sizingOptions: [.intrinsicContentSize]
        )
        defer { multiWindow.orderOut(nil) }

        let multiContentHeight = multiWindow.contentView?.frame.height ?? 0
        XCTAssertGreaterThan(multiContentHeight, 60)
        let multiButtonFrame = try XCTUnwrap(focusRingFrames(in: multiWindow.contentView).first)
        XCTAssertLessThan(multiButtonFrame.minY, multiContentHeight * 0.4, "Multi-line banner action button should align near top line")

        // 3. Sheet error banners keep vertical breathing room above footer Divider/buttons (no 0pt bottom flush seam)
        let tempDir = try TemporaryDirectory(prefix: "UILayoutSheetBanner")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let baseCustomHost = NSHostingView(
            rootView: NewCustomHotkeySheet()
                .environment(store)
                .environment(UIState())
        )
        let errorCustomHost = NSHostingView(
            rootView: NewCustomHotkeySheet(initialErrorMessage: "Simulated creation failure")
                .environment(store)
                .environment(UIState())
        )
        XCTAssertLessThanOrEqual(baseCustomHost.fittingSize.height, 540)
        XCTAssertLessThanOrEqual(errorCustomHost.fittingSize.height, 540)

        let baseMenuHost = NSHostingView(
            rootView: NewAppMenuShortcutSheet(initialDomain: nil)
                .environment(store)
                .environment(UIState())
        )
        let errorMenuHost = NSHostingView(
            rootView: NewAppMenuShortcutSheet(initialDomain: nil, initialErrorMessage: "Simulated menu error")
                .environment(store)
                .environment(UIState())
        )
        XCTAssertLessThanOrEqual(baseMenuHost.fittingSize.height, 540)
        XCTAssertLessThanOrEqual(errorMenuHost.fittingSize.height, 540)
    }

    func testSheetFootersPinnedInEmptyAndErrorStates() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutPinnedFooters")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        // 1. RunningAppMenuPickerSheet in non-running / denied state keeps Cancel pinned at bottom
        let (pickerWindow, _) = hostInWindow(
            RunningAppMenuPickerSheet(bundleID: "com.example.NotRunningApp") { _ in },
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { pickerWindow.orderOut(nil) }
        let pickerCancelFrame = try XCTUnwrap(
            buttonBoundsFrames(in: pickerWindow.contentView).max(by: { $0.minY < $1.minY })
        )
        XCTAssertGreaterThanOrEqual(pickerCancelFrame.maxY, 370)

        // 2. ImportProfileSheet with missing file error keeps Cancel pinned at bottom
        let missingURL = tempDir.appendingPathComponent("missing.json")
        let (errorImportWindow, _) = hostInWindow(
            ImportProfileSheet(fileURL: missingURL)
                .environment(store),
            size: NSSize(width: 660, height: 480),
            sizingOptions: []
        )
        defer { errorImportWindow.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        pumpRunLoop()
        let errorCancelFrame = try XCTUnwrap(
            buttonBoundsFrames(in: errorImportWindow.contentView).max(by: { $0.minY < $1.minY })
        )
        XCTAssertGreaterThanOrEqual(errorCancelFrame.maxY, 430)

        // 3. ImportProfileSheet with empty changes keeps Cancel pinned at bottom
        let emptyURL = tempDir.appendingPathComponent("empty.json")
        try ProfileCodec.encode(ShortcutProfile()).write(to: emptyURL)
        let (emptyImportWindow, _) = hostInWindow(
            ImportProfileSheet(fileURL: emptyURL)
                .environment(store),
            size: NSSize(width: 660, height: 480),
            sizingOptions: []
        )
        defer { emptyImportWindow.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        pumpRunLoop()
        let emptyCancelFrame = try XCTUnwrap(
            buttonBoundsFrames(in: emptyImportWindow.contentView).max(by: { $0.minY < $1.minY })
        )
        XCTAssertGreaterThanOrEqual(emptyCancelFrame.maxY, 430)

        // 4. ExportProfileSheet renders with proper width and non-collapsed form height
        let exportHost = NSHostingView(
            rootView: ExportProfileSheet()
                .environment(store)
        )
        XCTAssertEqual(exportHost.fittingSize.width, 440, accuracy: 2)
        XCTAssertGreaterThanOrEqual(exportHost.fittingSize.height, 240)
    }

    func testGuardedImportProfileSheetAtMinBoundsFitsFooter() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutGuardedImport")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let safeDoc = tempDir.appendingPathComponent("notes.txt")
        try Data("hello\n".utf8).write(to: safeDoc)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: safeDoc.path)

        let existing = CustomHotkey(
            name: "Existing",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        try store.addCustomHotkey(existing)

        let guardedProfile = ShortcutProfile(custom: [
            CustomHotkey(name: "Blocked", combo: nil, action: HotkeyAction(kind: .openURL, value: "/tmp/evil.sh")),
            CustomHotkey(id: existing.id, name: "Multi Script", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.control, .option, .command]), action: HotkeyAction(kind: .shellScript, value: "echo 1\necho 2")),
            CustomHotkey(name: "Local Notes", combo: nil, action: HotkeyAction(kind: .openURL, value: safeDoc.path))
        ])
        let profileURL = tempDir.appendingPathComponent("guarded-profile.json")
        try ProfileCodec.encode(guardedProfile).write(to: profileURL)

        let (importWindow, _) = hostInWindow(
            ImportProfileSheet(fileURL: profileURL)
                .environment(store),
            size: NSSize(width: 660, height: 480)
        )
        defer { importWindow.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        pumpRunLoop()

        XCTAssertLessThanOrEqual(importWindow.minSize.width, 660)
        XCTAssertLessThanOrEqual(importWindow.minSize.height, 480)
        let footerFocusRings = focusRingFrames(in: importWindow.contentView)
            .filter { $0.minY >= 400 }
            .sorted { $0.minX < $1.minX }
        XCTAssertEqual(footerFocusRings.count, 2, "Guarded ImportProfileSheet must render both Cancel and Apply Import inside 660x480")
        for frame in footerFocusRings {
            XCTAssertLessThanOrEqual(frame.maxY, 480)
            XCTAssertLessThanOrEqual(frame.maxX, 660)
        }
    }

    func testURLOrPathAndMenuTitleInputsAreFullWidth() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutFullWidthInputs")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        // 1. CustomHotkeyFormFields (.openURL) Name & URL or Path text fields >= 200pt
        let urlHotkey = CustomHotkey(
            name: "Docs",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "https://example.com/some/very/long/path")
        )
        let (urlWindow, _) = hostInWindow(
            CustomHotkeyFormFields(
                hotkey: .constant(urlHotkey),
                excludingEntryID: nil,
                shortcutsList: []
            )
            .environment(store),
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { urlWindow.orderOut(nil) }

        let editableCustomFields = allSubviews(in: urlWindow.contentView)
            .compactMap { $0 as? NSTextField }
            .filter { $0.isEditable && isEffectivelyVisible($0) }
        XCTAssertGreaterThanOrEqual(editableCustomFields.count, 2, "Expected Name and URL or Path NSTextFields")
        let urlField = try XCTUnwrap(
            editableCustomFields.first(where: { $0.stringValue == urlHotkey.action.value }),
            "Expected URL or Path NSTextField"
        )
        let urlFrame = urlField.convert(urlField.bounds, to: urlWindow.contentView)
        XCTAssertGreaterThanOrEqual(urlFrame.width, 200, "URL or Path text field must be full-width (>= 200pt), got \(urlFrame.width)")

        // 2. AppMenuShortcutFormFields Menu Title text field >= 200pt even at 480pt sheet min width
        let (menuWindow, _) = hostInWindow(
            AppMenuShortcutFormFields(
                domain: .constant(PreferenceDomains.global),
                menuTitle: .constant("Export as PDF…"),
                useFullPath: .constant(false),
                combo: .constant(nil),
                excludingEntryID: nil,
                onPickFromRunningApp: {}
            )
            .environment(store),
            size: NSSize(width: 480, height: 360),
            sizingOptions: []
        )
        defer { menuWindow.orderOut(nil) }

        let menuFields = allSubviews(in: menuWindow.contentView)
            .compactMap { $0 as? NSTextField }
            .filter { $0.isEditable && isEffectivelyVisible($0) }
        let menuTitleField = try XCTUnwrap(
            menuFields.first(where: { $0.stringValue == "Export as PDF…" }),
            "Expected Menu Title NSTextField"
        )
        let menuTitleFrame = menuTitleField.convert(menuTitleField.bounds, to: menuWindow.contentView)
        XCTAssertGreaterThanOrEqual(menuTitleFrame.width, 200, "Menu Title text field must be full-width (>= 200pt), got \(menuTitleFrame.width)")
    }

    @MainActor
    @Observable
    fileprivate final class DraftHotkeyTestModel {
        var hotkey = CustomHotkey(
            name: "Test",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
    }

    private struct DraftHotkeyTestView: View {
        @Bindable var model: DraftHotkeyTestModel
        let store: ShortcutStore
        let session: RecorderSession
        var isCreationMode: Bool

        var body: some View {
            CustomHotkeyFormFields(
                hotkey: $model.hotkey,
                excludingEntryID: nil,
                shortcutsList: [],
                isCreationMode: isCreationMode,
                recorderSession: session
            )
            .environment(store)
        }
    }

    func testCalmBlankCreationSheetNoWarningDividerAndRecorderStabilityOnClear() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutCalmAndClear")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        // 1. Calm blank NewCustomHotkeySheet initial state shows no empty-combo orange warning
        let (blankWindow, _) = hostInWindow(
            NewCustomHotkeySheet()
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 560, height: 420),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { blankWindow.orderOut(nil) }

        let blankTexts = accessibilityTextValues(in: blankWindow).map(\.text)
        XCTAssertTrue(
            blankTexts.contains(where: { $0.contains("Key Combination") }),
            "Expected AX tree to inspect blank NewCustomHotkeySheet labels; saw \(blankTexts)"
        )
        XCTAssertFalse(
            blankTexts.contains(where: { $0.contains("Key Combination is empty") || $0.contains("won't trigger globally") }),
            "Blank NewCustomHotkeySheet must not show empty-combo warning on initial open; saw \(blankTexts)"
        )

        // 2. Key Combination row has NO divider between recorder and warning, and recorderButtonFrame stays pinned when combo is set -> cleared
        let model = DraftHotkeyTestModel()
        let session = RecorderSession()

        let (formWindow, _) = hostInWindow(
            DraftHotkeyTestView(model: model, store: store, session: session, isCreationMode: true),
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { formWindow.orderOut(nil) }

        let initialRecorderFrame = try recorderButtonFrame(in: formWindow.contentView)

        // Set combo -> clear button appears at leading edge, recorder button stays pinned (minX/minY within 0.5pt)
        let testCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])
        model.hotkey.combo = testCombo
        pumpRunLoop()
        let withComboRecorderFrame = try recorderButtonFrame(in: formWindow.contentView)
        XCTAssertEqual(withComboRecorderFrame.minX, initialRecorderFrame.minX, accuracy: 0.5)
        XCTAssertEqual(withComboRecorderFrame.minY, initialRecorderFrame.minY, accuracy: 0.5)
        XCTAssertEqual(withComboRecorderFrame.width, initialRecorderFrame.width, accuracy: 0.5)

        // Clear combo back to nil -> clear button disappears AND empty-combo warning appears below in the same row
        model.hotkey.combo = nil
        pumpRunLoop()
        let clearedRecorderFrame = try recorderButtonFrame(in: formWindow.contentView)
        XCTAssertEqual(clearedRecorderFrame.minX, initialRecorderFrame.minX, accuracy: 0.5)
        XCTAssertEqual(clearedRecorderFrame.minY, initialRecorderFrame.minY, accuracy: 0.5)
        XCTAssertEqual(clearedRecorderFrame.width, initialRecorderFrame.width, accuracy: 0.5)

        // Verify empty-combo warning appeared after clearing and has NO divider separating it from Key Combination control
        let clearedTexts = accessibilityTextValues(in: formWindow)
        let emptyComboMatch = try XCTUnwrap(
            clearedTexts.first(where: { $0.text.contains("Key Combination is empty") }),
            "Expected empty-combo warning after clearing shortcut in creation form; saw \(clearedTexts.map(\.text))"
        )
        let contentView = try XCTUnwrap(formWindow.contentView)
        let emptyWarningInContent = contentView.convert(formWindow.convertFromScreen(emptyComboMatch.frame), from: nil)
        let emptyDividersBetween = horizontalDividerFrames(in: contentView).filter { div in
            div.midY > clearedRecorderFrame.maxY && div.midY < emptyWarningInContent.minY
        }
        XCTAssertTrue(
            emptyDividersBetween.isEmpty,
            "Expected zero divider lines between Key Combination control and empty-combo warning, found \(emptyDividersBetween)"
        )

        // Trigger validation warning inside Key Combination row and verify NO divider sits between recorder and warning
        let strictInterpreter = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: false)
        session.start(store: store, interpreter: strictInterpreter) { _ in }
        _ = session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: strictInterpreter,
            beep: {},
            onCommit: { _ in }
        )
        pumpRunLoop()
        defer { session.stop(store: store) }

        let validationTexts = accessibilityTextValues(in: formWindow)
        let validationMatch = try XCTUnwrap(
            validationTexts.first(where: { $0.text.contains("Include at least") }),
            "Expected validation warning in Key Combination row"
        )
        let windowWarningFrame = formWindow.convertFromScreen(validationMatch.frame)
        let warningInContent = contentView.convert(windowWarningFrame, from: nil)
        let dividersBetween = horizontalDividerFrames(in: contentView).filter { div in
            div.midY > clearedRecorderFrame.maxY && div.midY < warningInContent.minY
        }
        XCTAssertTrue(
            dividersBetween.isEmpty,
            "Expected zero divider lines between Key Combination control and its attached warning, found \(dividersBetween)"
        )
    }

    @MainActor
    @Observable
    fileprivate final class ConfiguratorTestModeModel {
        var mode = "compact"
        var minSize: NSSize {
            switch mode {
            case "script": NSSize(width: 600, height: 580)
            case "expanded": NSSize(width: 640, height: 560)
            default: NSSize(width: 520, height: 380)
            }
        }
        var idealSize: NSSize {
            switch mode {
            case "script": NSSize(width: 660, height: 620)
            case "expanded": NSSize(width: 740, height: 660)
            default: NSSize(width: 560, height: 420)
            }
        }
    }

    private struct ConfiguratorTestView: View {
        let model: ConfiguratorTestModeModel
        var body: some View {
            Color.clear
                .frame(minWidth: model.minSize.width, idealWidth: model.idealSize.width, maxWidth: .infinity,
                       minHeight: model.minSize.height, idealHeight: model.idealSize.height, maxHeight: .infinity)
                .background(SheetWindowConfigurator(minSize: model.minSize, idealSize: model.idealSize, layoutKey: model.mode))
        }
    }

    func testNewCustomHotkeySheetResizabilityAutoExpandAndExpandedEditor() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutResizableScriptSheet")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        // 1. Compact NewCustomHotkeySheet and NewAppMenuShortcutSheet gain .resizable on their NSWindow
        let (compactWindow, _) = hostInWindow(
            NewCustomHotkeySheet()
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 560, height: 420),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { compactWindow.orderOut(nil) }
        XCTAssertTrue(compactWindow.styleMask.contains(.resizable), "NewCustomHotkeySheet window must become .resizable")

        let (menuSheetWindow, _) = hostInWindow(
            NewAppMenuShortcutSheet(initialDomain: nil)
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 540, height: 420),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { menuSheetWindow.orderOut(nil) }
        XCTAssertTrue(menuSheetWindow.styleMask.contains(.resizable), "NewAppMenuShortcutSheet window must become .resizable")

        // 2. NewCustomHotkeySheet with .shellScript and .appleScript auto-expands height >= 560 with MonospacedScriptEditor visible & unclipped
        for kind in [HotkeyAction.Kind.shellScript, HotkeyAction.Kind.appleScript] {
            let scriptDraft = CustomHotkey(
                name: "Auto Expand \(kind.rawValue)",
                combo: nil,
                action: HotkeyAction(kind: kind, value: "echo line1\necho line2")
            )
            let (scriptWindow, _) = hostInWindow(
                NewCustomHotkeySheet(initialDraft: scriptDraft)
                    .environment(store)
                    .environment(UIState()),
                size: NSSize(width: 560, height: 420),
                styleMask: [.titled, .closable],
                sizingOptions: []
            )
            defer { scriptWindow.orderOut(nil) }
            pumpRunLoop(seconds: 0.35)

            let scriptContentSize = scriptWindow.contentRect(forFrameRect: scriptWindow.frame).size
            XCTAssertGreaterThanOrEqual(scriptContentSize.height, 560, "\(kind.rawValue) mode should auto-expand sheet height >= 560pt, got \(scriptContentSize.height)")
            XCTAssertGreaterThanOrEqual(scriptContentSize.width, 600, "\(kind.rawValue) mode should auto-expand sheet width >= 600pt, got \(scriptContentSize.width)")

            let scriptTextView = try XCTUnwrap(
                allSubviews(in: scriptWindow.contentView)
                    .compactMap { $0 as? NSTextView }
                    .first(where: { $0.isEditable && isEffectivelyVisible($0) }),
                "Expected visible MonospacedScriptEditor NSTextView for \(kind.rawValue)"
            )
            let scriptScroll = try XCTUnwrap(scriptTextView.enclosingScrollView)
            let scriptFrame = scriptScroll.convert(scriptScroll.bounds, to: scriptWindow.contentView)
            XCTAssertGreaterThanOrEqual(scriptFrame.height, 150, "MonospacedScriptEditor must not clip below 150pt for \(kind.rawValue)")
            XCTAssertLessThanOrEqual(scriptFrame.maxY, scriptContentSize.height)
        }

        // 3. SheetWindowConfigurator transitions cleanly across compact -> script -> expanded -> compact
        let modeModel = ConfiguratorTestModeModel()
        let (transitionWindow, _) = hostInWindow(
            ConfiguratorTestView(model: modeModel),
            size: NSSize(width: 560, height: 420),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { transitionWindow.orderOut(nil) }
        XCTAssertTrue(transitionWindow.styleMask.contains(.resizable))

        modeModel.mode = "script"
        pumpRunLoop(seconds: 0.4)
        let afterScript = transitionWindow.contentRect(forFrameRect: transitionWindow.frame).size
        XCTAssertGreaterThanOrEqual(afterScript.height, 580)
        XCTAssertGreaterThanOrEqual(afterScript.width, 660)

        modeModel.mode = "expanded"
        pumpRunLoop(seconds: 0.4)
        let afterExpanded = transitionWindow.contentRect(forFrameRect: transitionWindow.frame).size
        XCTAssertGreaterThanOrEqual(afterExpanded.height, 640)
        XCTAssertGreaterThanOrEqual(afterExpanded.width, 740)

        modeModel.mode = "compact"
        pumpRunLoop(seconds: 0.4)
        let afterContract = transitionWindow.contentRect(forFrameRect: transitionWindow.frame).size
        XCTAssertLessThan(afterContract.height, 460)
        XCTAssertLessThan(afterContract.width, 600)

        // If user manually drags larger, returning from script/expanded to compact preserves user size
        transitionWindow.setContentSize(NSSize(width: 820, height: 720))
        NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: transitionWindow)
        modeModel.mode = "script"
        pumpRunLoop(seconds: 0.4)
        modeModel.mode = "compact"
        pumpRunLoop(seconds: 0.4)
        let afterUserDragReturn = transitionWindow.contentRect(forFrameRect: transitionWindow.frame).size
        XCTAssertGreaterThanOrEqual(afterUserDragReturn.width, 815)
        XCTAssertGreaterThanOrEqual(afterUserDragReturn.height, 715)

        // Offscreen (non-visible) window is never mutated by SheetWindowConfigurator
        let offscreenModel = ConfiguratorTestModeModel()
        let offscreenController = NSHostingController(rootView: ConfiguratorTestView(model: offscreenModel))
        offscreenController.sizingOptions = []
        let offscreenWindow = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        offscreenWindow.contentViewController = offscreenController
        offscreenWindow.layoutIfNeeded()
        pumpRunLoop(seconds: 0.2)
        XCTAssertFalse(offscreenWindow.isVisible)
        XCTAssertFalse(offscreenWindow.styleMask.contains(.resizable))

        // 4. Expanded Editor mode stretches MonospacedScriptEditor vertically and grows with sheet height
        let expandedDraft = CustomHotkey(
            name: "Expanded Script",
            combo: nil,
            action: HotkeyAction(kind: .appleScript, value: "beep")
        )
        let (expandedWindow, _) = hostInWindow(
            NewCustomHotkeySheet(initialDraft: expandedDraft, initialEditorExpanded: true)
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 740, height: 660),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { expandedWindow.orderOut(nil) }

        let expandedTextView = try XCTUnwrap(
            allSubviews(in: expandedWindow.contentView)
                .compactMap { $0 as? NSTextView }
                .first(where: { $0.isEditable && isEffectivelyVisible($0) }),
            "Expected MonospacedScriptEditor in expanded mode"
        )
        let expandedScroll = try XCTUnwrap(expandedTextView.enclosingScrollView)
        let expandedFrameBefore = expandedScroll.convert(expandedScroll.bounds, to: expandedWindow.contentView)
        XCTAssertGreaterThanOrEqual(expandedFrameBefore.height, 260)

        expandedWindow.setContentSize(NSSize(width: 820, height: 800))
        pumpRunLoop()
        let expandedFrameAfter = expandedScroll.convert(expandedScroll.bounds, to: expandedWindow.contentView)
        XCTAssertGreaterThan(
            expandedFrameAfter.height,
            expandedFrameBefore.height + 100,
            "MonospacedScriptEditor must expand vertically when user resizes the sheet taller"
        )
    }
}
