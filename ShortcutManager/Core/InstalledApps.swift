import AppKit
import os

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

    /// Resolved LaunchServices metadata for one bundle identifier.
    private struct BundleMetadata: Sendable {
        let isInstalled: Bool
        let displayName: String
        let url: URL?
    }

    /// Lock-protected bundle-ID → metadata cache so SwiftUI view bodies never hit
    /// `NSWorkspace.urlForApplication` / `FileManager.displayName` on every render.
    /// Cleared on every `scan` (store reload) so installs and removals are picked up.
    private static let metadataCache = OSAllocatedUnfairLock(initialState: [String: BundleMetadata]())

    private static func metadata(for bundleID: String) -> BundleMetadata {
        if let cached = metadataCache.withLock({ $0[bundleID] }) {
            return cached
        }
        let resolved: BundleMetadata
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            resolved = BundleMetadata(
                isInstalled: true,
                displayName: stripAppSuffix(FileManager.default.displayName(atPath: url.path)),
                url: url
            )
        } else {
            resolved = BundleMetadata(isInstalled: false, displayName: bundleID, url: nil)
        }
        metadataCache.withLock { $0[bundleID] = resolved }
        return resolved
    }

    /// Drops all cached bundle metadata.
    static func invalidateMetadataCache() {
        metadataCache.withLock { $0.removeAll() }
    }

    /// Whether LaunchServices can resolve an application for `bundleID` (cached).
    static func isInstalled(bundleID: String) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return metadata(for: trimmed).isInstalled
    }

    /// Cached LaunchServices application bundle URL for `bundleID`, if installed.
    static func applicationURL(for bundleID: String) -> URL? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return metadata(for: trimmed).url
    }

    /// Scans the standard application folders (one level deep, plus Utilities). Safe to call off the main thread.
    static func scan(in roots: [URL] = searchRoots) -> [AppInfo] {
        invalidateMetadataCache()
        defer { invalidateMetadataCache() }
        var result: [String: AppInfo] = [:]
        let fm = FileManager.default
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { continue }
            for url in items where url.pathExtension == "app" {
                guard let info = appInfo(at: url), result[info.bundleID] == nil else { continue }
                result[info.bundleID] = info
            }
        }
        return result.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func appInfo(at url: URL) -> AppInfo? {
        guard url.pathExtension == "app", let bundle = Bundle(url: url) else { return nil }
        return appInfo(
            bundleID: bundle.bundleIdentifier,
            displayName: bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
            bundleName: bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
            fallbackName: url.deletingPathExtension().lastPathComponent,
            url: url
        )
    }

    static func appInfo(
        bundleID: String?,
        displayName: String?,
        bundleName: String?,
        fallbackName: String,
        url: URL
    ) -> AppInfo? {
        guard let trimmedID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedID.isEmpty else {
            return nil
        }
        let resolvedName = [displayName, bundleName, fallbackName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
        guard let resolvedName else { return nil }
        return AppInfo(bundleID: trimmedID, name: resolvedName, url: url)
    }

    static func stripAppSuffix(_ name: String) -> String {
        name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func displayName(for bundleID: String) -> String {
        if bundleID == PreferenceDomains.global { return "All Applications" }
        return metadata(for: bundleID).displayName
    }
}

/// Quits and reopens an app so it picks up changed NSUserKeyEquivalents.
@MainActor
enum AppRelauncher {
    /// CoreServices session daemons and system UI hosts that must not be terminated or relaunched.
    static let nonRelaunchableBundleIDs: Set<String> = [
        "com.apple.loginwindow",
        "com.apple.dock",
        "com.apple.windowmanager",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.finder"
    ]

    static func isRelaunchable(_ bundleID: String) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let selfID = Bundle.main.bundleIdentifier,
           trimmed.caseInsensitiveCompare(selfID) == .orderedSame {
            return false
        }
        return !nonRelaunchableBundleIDs.contains(trimmed.lowercased())
    }

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    @discardableResult
    static func relaunch(bundleID: String) async -> Bool {
        guard !Task.isCancelled, isRelaunchable(bundleID) else { return false }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard let url = running.first?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return false }
        for app in running {
            if !app.isTerminated && !app.terminate() {
                return false
            }
        }
        for _ in 0..<100 {
            guard !Task.isCancelled else { return false }
            if !running.contains(where: { !$0.isTerminated }) {
                break
            }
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
