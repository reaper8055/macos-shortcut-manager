import XCTest
@testable import ShortcutManager

final class InstalledAppsTests: XCTestCase {
    func testStripAppSuffix() {
        XCTAssertEqual(InstalledApps.stripAppSuffix("test.apple.app"), "test.apple")
        XCTAssertEqual(InstalledApps.stripAppSuffix("Safari"), "Safari")
    }

    @MainActor
    func testAppRelauncherCancellationAndSelfRejection() async {
        if let selfID = Bundle.main.bundleIdentifier {
            let selfRelaunch = await AppRelauncher.relaunch(bundleID: selfID)
            XCTAssertFalse(selfRelaunch)
        }

        let cancelledTask = Task { @MainActor in
            await AppRelauncher.relaunch(bundleID: "com.apple.Finder")
        }
        cancelledTask.cancel()
        let cancelledResult = await cancelledTask.value
        XCTAssertFalse(cancelledResult)
    }

    func testScanRejectsEmptyBundleIDAndEmptyDisplayNames() throws {
        let dummyURL = URL(fileURLWithPath: "/Applications/Dummy.app")
        XCTAssertNil(InstalledApps.appInfo(bundleID: nil, displayName: "App", bundleName: "App", fallbackName: "Dummy", url: dummyURL))
        XCTAssertNil(InstalledApps.appInfo(bundleID: "", displayName: "App", bundleName: "App", fallbackName: "Dummy", url: dummyURL))
        XCTAssertNil(InstalledApps.appInfo(bundleID: "   ", displayName: "App", bundleName: "App", fallbackName: "Dummy", url: dummyURL))
        XCTAssertNil(InstalledApps.appInfo(bundleID: "com.example.Empty", displayName: "", bundleName: "  ", fallbackName: "", url: dummyURL))

        let resolved = InstalledApps.appInfo(bundleID: "com.example.Valid", displayName: "", bundleName: "Valid App", fallbackName: "Fallback", url: dummyURL)
        XCTAssertEqual(resolved?.name, "Valid App")

        let tempDir = try TemporaryDirectory(prefix: "InstalledAppsScan")
        defer { tempDir.cleanup() }

        func writeAppBundle(folderName: String, infoPlist: [String: Any]) throws {
            let contentsDir = tempDir.appendingPathComponent(folderName, isDirectory: true)
                .appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contentsDir, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
            try data.write(to: contentsDir.appendingPathComponent("Info.plist"))
        }

        try writeAppBundle(folderName: "Valid.app", infoPlist: [
            "CFBundleIdentifier": "com.example.ValidApp",
            "CFBundleDisplayName": "Valid App"
        ])
        try writeAppBundle(folderName: "EmptyID.app", infoPlist: [
            "CFBundleIdentifier": "   ",
            "CFBundleDisplayName": "Empty ID App"
        ])
        try writeAppBundle(folderName: "MissingID.app", infoPlist: [
            "CFBundleDisplayName": "Missing ID App"
        ])

        let scanned = InstalledApps.scan(in: [tempDir.url])
        XCTAssertEqual(scanned.map(\.bundleID), ["com.example.ValidApp"])
        XCTAssertEqual(scanned.map(\.name), ["Valid App"])
    }

    @MainActor
    func testAppRelauncherBlocklistsCoreServicesDaemons() async {
        let blocklisted = [
            "com.apple.loginwindow",
            "com.apple.dock",
            "com.apple.WindowManager",
            "com.apple.SystemUIServer",
            "com.apple.ControlCenter",
            "com.apple.notificationcenterui",
            "com.apple.Finder",
            "com.apple.finder"
        ]
        for bundleID in blocklisted {
            XCTAssertFalse(AppRelauncher.isRelaunchable(bundleID), "\(bundleID) must be blocklisted")
            let relaunched = await AppRelauncher.relaunch(bundleID: bundleID)
            XCTAssertFalse(relaunched, "relaunch must return false for \(bundleID)")
        }
        XCTAssertTrue(AppRelauncher.isRelaunchable("com.apple.TextEdit"))
        XCTAssertFalse(AppRelauncher.isRelaunchable("   "))
    }
}
