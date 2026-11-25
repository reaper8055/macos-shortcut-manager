import AppKit

/// An installed application bundle.
struct AppInfo: Identifiable, Hashable, Sendable {
    let bundleID: String
    let name: String
    let url: URL
    var id: String { bundleID }
}

enum InstalledApps {
    static let searchRoots: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/Applications/Utilities"),
        URL(fileURLWithPath: "/System/Applications"),
        URL(fileURLWithPath: "/System/Applications/Utilities"),
        URL(fileURLWithPath: "/System/Library/CoreServices"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    /// Scans the standard application folders (one level deep, plus Utilities). Safe to call off the main thread.
    static func scan() -> [AppInfo] {
        var result: [String: AppInfo] = [:]
        let fm = FileManager.default
        for root in searchRoots {
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { continue }
            for url in items where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, result[id] == nil else { continue }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                result[id] = AppInfo(bundleID: id, name: name, url: url)
            }
        }
        return result.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func stripAppSuffix(_ name: String) -> String {
        name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func displayName(for bundleID: String) -> String {
        if bundleID == PreferenceDomains.global { return "All Applications" }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return stripAppSuffix(FileManager.default.displayName(atPath: url.path))
        }
        return bundleID
    }
}

/// Quits and reopens an app so it picks up changed NSUserKeyEquivalents.
@MainActor
enum AppRelauncher {
    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    @discardableResult
    static func relaunch(bundleID: String) async -> Bool {
        guard !Task.isCancelled else { return false }
        if let selfID = Bundle.main.bundleIdentifier, bundleID == selfID {
            return false
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard let url = running.first?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return false }
        for app in running { app.terminate() }
        for _ in 0..<100 where !Task.isCancelled && running.contains(where: { !$0.isTerminated }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard !Task.isCancelled, running.allSatisfy(\.isTerminated) else { return false }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return true
        } catch {
            return false
        }
    }
}
