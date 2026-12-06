import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ShortcutManager

/// Settings window, menu bar popover and overlay layout geometry.
@MainActor
final class SettingsAndOverlaysLayoutTests: XCTestCase, UILayoutTestHarness {
    func testSettingsViewAtMinWidthHasNoOverflowAndFitsTabs() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutSettings")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()
        try await store.createBackup(reason: "Pre-layout snapshot")

        let (window, _) = hostInWindow(
            SettingsView()
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 580, height: 480),
            sizingOptions: [.minSize, .intrinsicContentSize, .maxSize]
        )
        defer { window.orderOut(nil) }

        XCTAssertEqual(window.minSize.width, 580, accuracy: 1)
        XCTAssertEqual(window.maxSize.width, 580, accuracy: 1)
        XCTAssertGreaterThanOrEqual(window.minSize.height, 480)

        let titlebarAndContentViews = allSubviews(in: window.contentView?.superview)
        let visibleClippedIndicators = titlebarAndContentViews.filter {
            String(describing: type(of: $0)).contains("ClippedItemsIndicator") && isEffectivelyVisible($0)
        }
        XCTAssertTrue(
            visibleClippedIndicators.isEmpty,
            "SettingsView must not show >> toolbar overflow indicator at 580pt width"
        )

        if let tabControl = titlebarAndContentViews.compactMap({ $0 as? NSSegmentedControl }).first {
            XCTAssertEqual(tabControl.segmentCount, 5)
            XCTAssertLessThanOrEqual(tabControl.frame.width, 580)
            XCTAssertGreaterThanOrEqual(tabControl.frame.width + 1, tabControl.fittingSize.width)
        }

        let (backupsWindow, _) = hostInWindow(
            BackupsSettingsTab(presentedError: .constant(nil))
                .environment(store),
            size: NSSize(width: 580, height: 480),
            sizingOptions: []
        )
        defer { backupsWindow.orderOut(nil) }

        let backupsContent = try XCTUnwrap(backupsWindow.contentView)
        let headerButtons = buttonBoundsFrames(in: backupsContent)
        XCTAssertGreaterThanOrEqual(headerButtons.count, 2)
        // Header row has "Reveal in Finder" and "Create Snapshot Now" side-by-side without overlap or truncation.
        let revealFrame = headerButtons[0]
        let snapshotFrame = headerButtons[1]
        XCTAssertGreaterThanOrEqual(revealFrame.width, textWidth("Reveal in Finder") + 16)
        XCTAssertGreaterThanOrEqual(snapshotFrame.width, textWidth("Create Snapshot Now") + 16)
        XCTAssertLessThanOrEqual(revealFrame.maxX, snapshotFrame.minX)
        XCTAssertLessThanOrEqual(snapshotFrame.maxX, 580)

        let rowFocusRings = allSubviews(in: backupsContent)
            .filter { String(describing: type(of: $0)) == "_FocusRingView" }
            .map { $0.convert($0.bounds, to: backupsContent) }
            .filter { $0.minY > 50 && $0.minY < 380 }
            .sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
        let restoreFrame = try XCTUnwrap(rowFocusRings.first, "Expected Restore… row button frame")
        XCTAssertGreaterThanOrEqual(restoreFrame.width, textWidth("Restore…") + 16)
        XCTAssertGreaterThanOrEqual(rowFocusRings.count, 2)
        if rowFocusRings.count >= 2 {
            let inspectFrame = rowFocusRings[1]
            XCTAssertGreaterThanOrEqual(inspectFrame.width, textWidth("Inspect…") + 16)
            XCTAssertLessThanOrEqual(restoreFrame.maxX, inspectFrame.minX)
        }

        let footerButtons = buttonBoundsFrames(in: backupsContent)
            .filter { $0.minY >= 380 }
            .sorted { $0.minX < $1.minX }
        XCTAssertGreaterThanOrEqual(footerButtons.count, 2)
        if footerButtons.count >= 2 {
            XCTAssertGreaterThanOrEqual(footerButtons[0].width, textWidth("Compare Snapshots…") + 16)
            XCTAssertGreaterThanOrEqual(footerButtons[1].width, textWidth("Refresh") + 16)
            XCTAssertLessThanOrEqual(footerButtons[0].maxX, footerButtons[1].minX)
            XCTAssertLessThanOrEqual(footerButtons[1].maxX, 580)
        }
    }

    func testMenuBarViewAt360WidthIsCompactAndBounded() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutMenuBar")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let sparseHost = NSHostingView(
            rootView: MenuBarView()
                .environment(store)
                .environment(UIState())
        )
        let sparseSize = sparseHost.fittingSize
        XCTAssertEqual(sparseSize.width, 360, accuracy: 1)
        XCTAssertLessThan(sparseSize.height, 260)

        let (sparseWindow, _) = hostInWindow(
            MenuBarView()
                .environment(store)
                .environment(UIState()),
            size: sparseSize,
            styleMask: [.borderless],
            sizingOptions: [.intrinsicContentSize]
        )
        defer { sparseWindow.orderOut(nil) }

        let sparseContent = try XCTUnwrap(sparseWindow.contentView)
        let footerFrames = buttonBoundsFrames(in: sparseContent)
            .filter { $0.minY >= sparseSize.height - 50 }
            .sorted { $0.minX < $1.minX }
        XCTAssertEqual(footerFrames.count, 3)
        let expectedTitles = ["Open Shortcut Manager", "Settings…", "Quit"]
        for (frame, title) in zip(footerFrames, expectedTitles) {
            XCTAssertGreaterThanOrEqual(
                frame.width,
                textWidth(title) + 16,
                "\(title) footer button must not truncate in MenuBarView"
            )
        }
        XCTAssertLessThanOrEqual(footerFrames[0].maxX, footerFrames[1].minX)
        XCTAssertLessThanOrEqual(footerFrames[1].maxX, footerFrames[2].minX)
        XCTAssertLessThanOrEqual(footerFrames[2].maxX, 360)

        for index in 0..<8 {
            try store.addCustomHotkey(CustomHotkey(
                name: "Very Long Custom Action Title \(index) That Should Truncate Gracefully",
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A + index), modifiers: [.control, .option, .command]),
                action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
            ))
        }
        store.backgroundError = PresentableError(title: "Error", message: "Sample long background warning message that wraps cleanly.")
        store.lastActionFeedback = ActionFeedback(message: "Executed Very Long Custom Action Title 0 successfully", isError: false)

        let denseHost = NSHostingView(
            rootView: MenuBarView()
                .environment(store)
                .environment(UIState())
        )
        let denseSize = denseHost.fittingSize
        XCTAssertEqual(denseSize.width, 360, accuracy: 1)
        XCTAssertLessThanOrEqual(denseSize.height, 560)
    }

    func testCheatSheetHeaderDoesNotClipCloseHintWithVeryLongAppName() async throws {
        let items = [
            MenuItemInfo(
                path: ["File", "Export Very Long Menu Path For Testing Truncation"],
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command, .shift]),
                isEnabled: true
            )
        ]
        let shortHost = NSHostingView(
            rootView: CheatSheetView(
                appName: "Safari",
                appIcon: nil,
                items: items,
                isPreview: true,
                onClose: {}
            )
            .frame(width: 600, height: 340)
        )
        let longHost = NSHostingView(
            rootView: CheatSheetView(
                appName: "Extremely Long Enterprise Application Name That Must Truncate Gracefully",
                appIcon: nil,
                items: items,
                isPreview: true,
                onClose: {}
            )
            .frame(width: 600, height: 340)
        )
        XCTAssertLessThanOrEqual(longHost.fittingSize.width, 601)
        XCTAssertEqual(longHost.fittingSize.width, shortHost.fittingSize.width, accuracy: 1)

        let (shortWindow, _) = hostInWindow(
            CheatSheetView(appName: "Safari", appIcon: nil, items: items, isPreview: true, onClose: {}),
            size: NSSize(width: 600, height: 340),
            styleMask: [.borderless],
            sizingOptions: []
        )
        defer { shortWindow.orderOut(nil) }
        let (longWindow, _) = hostInWindow(
            CheatSheetView(
                appName: "Extremely Long Enterprise Application Name That Must Truncate Gracefully",
                appIcon: nil,
                items: items,
                isPreview: true,
                onClose: {}
            ),
            size: NSSize(width: 600, height: 340),
            styleMask: [.borderless],
            sizingOptions: []
        )
        defer { longWindow.orderOut(nil) }

        let shortCloseFocus = try XCTUnwrap(focusRingFrames(in: shortWindow.contentView).first)
        let longCloseFocus = try XCTUnwrap(focusRingFrames(in: longWindow.contentView).first)
        XCTAssertEqual(longCloseFocus.minX, shortCloseFocus.minX, accuracy: 0.5)
        XCTAssertEqual(longCloseFocus.width, shortCloseFocus.width, accuracy: 0.5)
        XCTAssertLessThanOrEqual(longCloseFocus.maxX, 600)
    }

    private func assertDimmedPlainPlaceholder(_ field: NSTextField, expected: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let attributed = try XCTUnwrap(field.placeholderAttributedString, "Expected placeholderAttributedString", file: file, line: line)
        XCTAssertEqual(attributed.string, expected, file: file, line: line)
        let fullRange = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttributes(in: fullRange) { attrs, _, _ in
            XCTAssertNil(attrs[.link], "Placeholder text must not carry link styling", file: file, line: line)
            XCTAssertEqual(
                attrs[.foregroundColor] as? NSColor,
                NSColor.placeholderTextColor,
                "Placeholder text must use NSColor.placeholderTextColor",
                file: file,
                line: line
            )
        }
    }

    func testPlaceholderDimmingScriptStretchAndSettingsCohesion() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutPlaceholderCohesion")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()
        try await store.createBackup(reason: "Settings Cohesion")

        // 1. URL or Path and Menu Title placeholders use dimmed placeholderTextColor with zero blue link attributes
        let blankURLHotkey = CustomHotkey(
            name: "",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "")
        )
        let (urlPlaceholderWindow, _) = hostInWindow(
            CustomHotkeyFormFields(
                hotkey: .constant(blankURLHotkey),
                excludingEntryID: nil,
                shortcutsList: []
            )
            .environment(store),
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { urlPlaceholderWindow.orderOut(nil) }

        let urlField = try XCTUnwrap(
            allSubviews(in: urlPlaceholderWindow.contentView)
                .compactMap { $0 as? NSTextField }
                .first(where: { $0.isEditable && $0.accessibilityLabel() == "URL or Path" })
        )
        try assertDimmedPlainPlaceholder(urlField, expected: "https://example.com or ~/Documents/Notes.pdf")

        let (menuPlaceholderWindow, _) = hostInWindow(
            AppMenuShortcutFormFields(
                domain: .constant(PreferenceDomains.global),
                menuTitle: .constant(""),
                useFullPath: .constant(false),
                combo: .constant(nil),
                excludingEntryID: nil,
                onPickFromRunningApp: {}
            )
            .environment(store),
            size: NSSize(width: 480, height: 360),
            sizingOptions: []
        )
        defer { menuPlaceholderWindow.orderOut(nil) }

        let menuField = try XCTUnwrap(
            allSubviews(in: menuPlaceholderWindow.contentView)
                .compactMap { $0 as? NSTextField }
                .first(where: { $0.isEditable && $0.accessibilityLabel() == "Menu Title" })
        )
        try assertDimmedPlainPlaceholder(menuField, expected: "Exact menu item title")

        // 2. Inline script editor in NewCustomHotkeySheet stretches to footer at default size and grows on resize (zero dead whitespace)
        for kind in [HotkeyAction.Kind.shellScript, HotkeyAction.Kind.appleScript] {
            let scriptDraft = CustomHotkey(
                name: "Stretch \(kind.rawValue)",
                combo: nil,
                action: HotkeyAction(kind: kind, value: "echo stretch")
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

            let scriptTextView = try XCTUnwrap(
                allSubviews(in: scriptWindow.contentView)
                    .compactMap { $0 as? NSTextView }
                    .first(where: { $0.isEditable && isEffectivelyVisible($0) })
            )
            let scriptScroll = try XCTUnwrap(scriptTextView.enclosingScrollView)
            let scrollFrameBefore = scriptScroll.convert(scriptScroll.bounds, to: scriptWindow.contentView)
            let createButtonBefore = try XCTUnwrap(buttonBoundsFrames(in: scriptWindow.contentView).max(by: { $0.minY < $1.minY }))
            let gapBefore = createButtonBefore.minY - scrollFrameBefore.maxY
            XCTAssertGreaterThanOrEqual(scrollFrameBefore.height, 200, "Script editor should stretch vertically to fill card space for \(kind.rawValue)")
            XCTAssertLessThanOrEqual(gapBefore, 75, "Dead whitespace below script editor (\(gapBefore)pt) should not exceed card/footer chrome for \(kind.rawValue)")

            scriptWindow.setContentSize(NSSize(width: 760, height: 780))
            pumpRunLoop(seconds: 0.25)
            let scrollFrameAfter = scriptScroll.convert(scriptScroll.bounds, to: scriptWindow.contentView)
            let createButtonAfter = try XCTUnwrap(buttonBoundsFrames(in: scriptWindow.contentView).max(by: { $0.minY < $1.minY }))
            let gapAfter = createButtonAfter.minY - scrollFrameAfter.maxY
            XCTAssertGreaterThanOrEqual(scrollFrameAfter.height, scrollFrameBefore.height + 120, "Script editor must stretch when resizing \(kind.rawValue) sheet taller")
            XCTAssertLessThanOrEqual(gapAfter, 75, "Dead whitespace must stay compact (\(gapAfter)pt) after resizing \(kind.rawValue) sheet taller")
        }

        // 3. All 5 Settings tabs use cohesive 20pt-inset full-width geometry (no narrow .formStyle(.grouped) centering)
        let settingsTabs: [(name: String, expectTrailingControl: Bool, view: AnyView)] = [
            ("General", true, AnyView(GeneralSettingsTab().environment(store))),
            ("Cheat Sheet", true, AnyView(CheatSheetSettingsTab())),
            ("Permissions", true, AnyView(PermissionsSettingsTab())),
            ("Profiles", false, AnyView(ProfilesSettingsTab(presentedSheet: .constant(nil)).environment(store).environment(UIState()))),
            ("Backups", true, AnyView(BackupsSettingsTab(presentedError: .constant(nil)).environment(store)))
        ]

        for tab in settingsTabs {
            let (tabWindow, _) = hostInWindow(
                tab.view,
                size: NSSize(width: 580, height: 480),
                sizingOptions: []
            )
            defer { tabWindow.orderOut(nil) }

            let contentView = try XCTUnwrap(tabWindow.contentView)
            let rawAXTexts = accessibilityTextValues(in: tabWindow)
            var axTextFrames: [NSRect] = []
            for item in rawAXTexts where !item.text.hasPrefix("TestAXWindow-") {
                let converted = contentView.convert(tabWindow.convertFromScreen(item.frame), from: nil)
                if converted.width > 4 && converted.width < 570 && converted.height > 4 && converted.height < 120 {
                    axTextFrames.append(converted)
                }
            }
            var rawControls: [NSRect] = []
            for view in allSubviews(in: contentView) {
                guard let control = view as? NSControl,
                      !(control is NSScroller),
                      isEffectivelyVisible(control),
                      control.frame.width > 10 else { continue }
                rawControls.append(control.convert(control.bounds, to: contentView))
            }
            let buttonFrames: [NSRect] = buttonBoundsFrames(in: contentView)
            let interactiveFrames: [NSRect] = (rawControls + buttonFrames).filter {
                $0.width > 0 && $0.width < 570 && $0.height > 0
            }
            let combinedFrames: [NSRect] = axTextFrames + interactiveFrames
            let minContentX = try XCTUnwrap(combinedFrames.map(\.minX).min(), "Expected content frames in \(tab.name) tab")
            XCTAssertGreaterThanOrEqual(minContentX, 16)
            XCTAssertLessThanOrEqual(
                minContentX,
                45,
                "\(tab.name) tab must align cleanly near 20pt left margin at 580pt width (got minX \(minContentX))"
            )

            if tab.expectTrailingControl {
                let maxControlX = try XCTUnwrap(interactiveFrames.map(\.maxX).max(), "Expected trailing controls in \(tab.name) tab")
                XCTAssertGreaterThanOrEqual(
                    maxControlX,
                    510,
                    "\(tab.name) tab controls must span full width near 560pt at 580pt width (got maxX \(maxControlX))"
                )
                XCTAssertLessThanOrEqual(maxControlX, 565)
            }

            if tab.name == "General" {
                let switchCount = allSubviews(in: contentView)
                    .compactMap { $0 as? NSSwitch }
                    .filter { isEffectivelyVisible($0) }
                    .count
                XCTAssertEqual(switchCount, 4, "GeneralSettingsTab must expose 4 native NSSwitch controls")
            }
        }
    }
}
