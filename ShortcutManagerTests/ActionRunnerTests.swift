import XCTest
@testable import ShortcutManager

@MainActor
final class ActionRunnerTests: XCTestCase {
    private var tempDir: TemporaryDirectory!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "ActionRunnerTests")
    }

    override func tearDown() async throws {
        tempDir?.cleanup()
    }

    func testValidateOpenURLRejectsEmptyAndControlCharacters() {
        for invalid in ["", "   \t ", "https://example.com\npath", "https://example.com\rpath"] {
            if case .failure = ActionRunner.validateOpenURL(invalid) {
                // expected
            } else {
                XCTFail("Expected invalid URL failure for \(invalid.debugDescription)")
            }
        }
    }

    func testValidateOpenURLHTTPValidationAndTrimming() {
        for noHost in ["https://", "http:///path", "https://:8080"] {
            if case .failure(let msg) = ActionRunner.validateOpenURL(noHost) {
                XCTAssertEqual(msg, "Invalid HTTP(S) URL")
            } else {
                XCTFail("Expected Invalid HTTP(S) URL for \(noHost)")
            }
        }

        if case .success(let trimmedHTTP) = ActionRunner.validateOpenURL("  http://example.com/docs?q=1  ") {
            XCTAssertEqual(trimmedHTTP.absoluteString, "http://example.com/docs?q=1")
        } else {
            XCTFail("Expected trimmed http URL to succeed")
        }
    }

    func testValidateOpenURLBlocksDisallowedSchemesAndLocalExecutableTargets() {
        for blockedScheme in ["ftp://example.com", "mailto:user@example.com", "tel:+15550100", "ssh://host"] {
            if case .failure(let msg) = ActionRunner.validateOpenURL(blockedScheme) {
                XCTAssertTrue(msg.contains("Blocked URL scheme"))
            } else {
                XCTFail("Expected blocked scheme for \(blockedScheme)")
            }
        }

        let appContentsFile = tempDir.appendingPathComponent("Inner.app/Contents/Info.plist")
        let workflowFile = tempDir.appendingPathComponent("Auto.workflow/Contents/document.wflow")
        let scptdFile = tempDir.appendingPathComponent("Script.scptd/Contents/Info.plist")
        let actionBundleFile = tempDir.appendingPathComponent("Step.action/Contents/Info.plist")
        let prefpaneFile = tempDir.appendingPathComponent("Pane.prefpane/Contents/Info.plist")
        let sparsebundleFile = tempDir.appendingPathComponent("Disk.sparsebundle/Info.plist")
        for blockedPath in [
            appContentsFile.path,
            workflowFile.path,
            scptdFile.path,
            actionBundleFile.path,
            prefpaneFile.path,
            sparsebundleFile.path,
            tempDir.appendingPathComponent("script.py").path,
            tempDir.appendingPathComponent("tool.js").path,
            tempDir.appendingPathComponent("module.cjs").path,
            tempDir.appendingPathComponent("run.fish").path,
            tempDir.appendingPathComponent("script.jxa").path,
            tempDir.appendingPathComponent("install.pkg").path,
            tempDir.appendingPathComponent("install.mpkg").path,
            tempDir.appendingPathComponent("archive.xip").path,
            tempDir.appendingPathComponent("disk.dmg").path,
            tempDir.appendingPathComponent("disk.sparseimage").path,
            tempDir.appendingPathComponent("disk.iso").path,
            tempDir.appendingPathComponent("disk.img").path,
            tempDir.appendingPathComponent("shell.terminal").path,
            tempDir.appendingPathComponent("link.webloc").path,
            tempDir.appendingPathComponent("link.inetloc").path,
            tempDir.appendingPathComponent("link.fileloc").path,
            tempDir.appendingPathComponent("link.ftploc").path,
            tempDir.appendingPathComponent("link.afploc").path,
            tempDir.appendingPathComponent("link.mailloc").path,
            tempDir.appendingPathComponent("screen.saver").path,
            tempDir.appendingPathComponent("profile.mobileconfig").path,
            "file://attacker.example/share/notes.txt"
        ] {
            if case .failure = ActionRunner.validateOpenURL(blockedPath) {
                // expected
            } else {
                XCTFail("Expected blocked local path for \(blockedPath)")
            }
        }
    }

    func testValidateOpenURLAllowsSafeDocumentAndTilde() throws {
        let safeMarkdown = tempDir.appendingPathComponent("readme.md")
        try Data("# Title\n".utf8).write(to: safeMarkdown)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: safeMarkdown.path)
        if case .success(let localURL) = ActionRunner.validateOpenURL(safeMarkdown.path) {
            XCTAssertTrue(localURL.isFileURL)
            XCTAssertEqual(localURL.path, safeMarkdown.resolvingSymlinksInPath().standardizedFileURL.path)
        } else {
            XCTFail("Expected safe markdown file to pass")
        }

        // Localhost file:// URL and non-existent plain document paths remain allowed
        let localhostURL = "file://localhost" + safeMarkdown.path
        if case .success(let resolvedLocalhost) = ActionRunner.validateOpenURL(localhostURL) {
            XCTAssertTrue(resolvedLocalhost.isFileURL)
        } else {
            XCTFail("Expected file://localhost URL to pass for safe document")
        }

        let nonExistentDoc = tempDir.appendingPathComponent("future-notes.pdf")
        if case .success(let docURL) = ActionRunner.validateOpenURL(nonExistentDoc.path) {
            XCTAssertTrue(docURL.isFileURL)
        } else {
            XCTFail("Expected non-existent plain PDF path to pass")
        }

        if case .success(let homeURL) = ActionRunner.validateOpenURL("~") {
            XCTAssertTrue(homeURL.isFileURL)
            XCTAssertEqual(homeURL.path, FileManager.default.homeDirectoryForCurrentUser.path)
        } else {
            XCTFail("Expected tilde home directory to pass")
        }
    }

    func testValidateOpenURLResolvesSymlinksAndRejectsAliasesAndBidi() throws {
        let safeDoc = tempDir.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: safeDoc)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: safeDoc.path)

        let symlinkToSafe = tempDir.appendingPathComponent("alias-notes.txt")
        try FileManager.default.createSymbolicLink(at: symlinkToSafe, withDestinationURL: safeDoc)

        if case .success(let resolved) = ActionRunner.validateOpenURL(symlinkToSafe.path) {
            XCTAssertEqual(resolved.path, safeDoc.resolvingSymlinksInPath().standardizedFileURL.path)
        } else {
            XCTFail("Expected symlink to safe text file to resolve and succeed")
        }

        // Finder alias file must be rejected
        let aliasURL = tempDir.appendingPathComponent("FinderAlias")
        let bookmarkData = try safeDoc.bookmarkData(
            options: .suitableForBookmarkFile,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        try URL.writeBookmarkData(bookmarkData, to: aliasURL)
        if case .failure = ActionRunner.validateOpenURL(aliasURL.path) {
            // expected
        } else {
            XCTFail("Expected Finder alias file to be blocked")
        }

        // Bidi control characters must be rejected
        if case .failure = ActionRunner.validateOpenURL("https://example.com/\u{202E}txt.exe") {
            // expected
        } else {
            XCTFail("Expected bidi override in URL to be blocked")
        }
    }

    func testRunSurfacesValidationMessagesForInvalidInputsAndMissingApp() async {
        let badURLRun = await ActionRunner.run(HotkeyAction(kind: .openURL, value: "https://"))
        XCTAssertFalse(badURLRun.success)
        XCTAssertEqual(badURLRun.output, "Invalid HTTP(S) URL")

        let blankURL = await ActionRunner.run(HotkeyAction(kind: .openURL, value: "   "))
        XCTAssertFalse(blankURL.success)

        let blankShortcut = await ActionRunner.run(HotkeyAction(kind: .runShortcut, value: "   "))
        XCTAssertFalse(blankShortcut.success)
        XCTAssertEqual(blankShortcut.output, "Invalid shortcut name")

        let missingApp = await ActionRunner.run(HotkeyAction(kind: .launchApp, value: "  com.example.DefinitelyMissingApp  "))
        XCTAssertFalse(missingApp.success)
        XCTAssertEqual(missingApp.output, "App not found: com.example.DefinitelyMissingApp")

        let blankApp = await ActionRunner.run(HotkeyAction(kind: .launchApp, value: "   "))
        XCTAssertFalse(blankApp.success)
        XCTAssertEqual(blankApp.output, "Invalid application bundle identifier")

        let controlApp = await ActionRunner.run(HotkeyAction(kind: .launchApp, value: "com.apple.Finder\n--evil"))
        XCTAssertFalse(controlApp.success)
        XCTAssertEqual(controlApp.output, "Invalid application bundle identifier")

        let emptyShell = await ActionRunner.run(HotkeyAction(kind: .shellScript, value: "   \n "))
        XCTAssertFalse(emptyShell.success)
        XCTAssertEqual(emptyShell.output, "Invalid shell script")

        let nulShell = await ActionRunner.run(HotkeyAction(kind: .shellScript, value: "echo hi\0echo bye"))
        XCTAssertFalse(nulShell.success)
        XCTAssertEqual(nulShell.output, "Invalid shell script")

        let bidiShell = await ActionRunner.run(HotkeyAction(kind: .shellScript, value: "echo \u{202E}hi"))
        XCTAssertFalse(bidiShell.success)
        XCTAssertEqual(bidiShell.output, "Invalid shell script")

        let emptyAppleScript = await ActionRunner.run(HotkeyAction(kind: .appleScript, value: "   "))
        XCTAssertFalse(emptyAppleScript.success)
        XCTAssertEqual(emptyAppleScript.output, "Invalid AppleScript")

        let nulAppleScript = await ActionRunner.run(HotkeyAction(kind: .appleScript, value: "beep\0"))
        XCTAssertFalse(nulAppleScript.success)
        XCTAssertEqual(nulAppleScript.output, "Invalid AppleScript")
    }
}
