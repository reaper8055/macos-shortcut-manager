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
}
