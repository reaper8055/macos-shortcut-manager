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
        for blockedPath in [
            appContentsFile.path,
            workflowFile.path,
            scptdFile.path,
            tempDir.appendingPathComponent("script.py").path,
            tempDir.appendingPathComponent("tool.js").path,
            tempDir.appendingPathComponent("install.pkg").path,
            tempDir.appendingPathComponent("disk.dmg").path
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
        } else {
            XCTFail("Expected safe markdown file to pass")
        }

        if case .success(let homeURL) = ActionRunner.validateOpenURL("~") {
            XCTAssertTrue(homeURL.isFileURL)
            XCTAssertEqual(homeURL.path, FileManager.default.homeDirectoryForCurrentUser.path)
        } else {
            XCTFail("Expected tilde home directory to pass")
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

        let missingApp = await ActionRunner.run(HotkeyAction(kind: .launchApp, value: "com.example.DefinitelyMissingApp"))
        XCTAssertFalse(missingApp.success)
        XCTAssertTrue(missingApp.output.contains("App not found"))
    }
}
