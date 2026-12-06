import AppKit
import ApplicationServices
import SwiftUI
import XCTest
@testable import ShortcutManager

/// Shared helpers for the UI layout / end-to-end test suites. Conform a `@MainActor` XCTestCase
/// subclass to get window hosting, view-tree queries, and accessibility-tree lookups.
@MainActor
protocol UILayoutTestHarness {}

extension UILayoutTestHarness {
    // MARK: - Run loop & hosting

    func pumpRunLoop(seconds: TimeInterval = 0.25) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    func hostInWindow<V: View>(
        _ rootView: V,
        size: NSSize,
        styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable],
        sizingOptions: NSHostingSizingOptions = [.minSize, .intrinsicContentSize],
        origin: NSPoint = NSPoint(x: 100, y: 100),
        settleSeconds: TimeInterval = 0.25
    ) -> (window: NSWindow, controller: NSHostingController<V>) {
        let controller = NSHostingController(rootView: rootView)
        controller.sizingOptions = sizingOptions
        let window = NSWindow(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.contentViewController = controller
        window.setContentSize(size)
        window.orderBack(nil)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        pumpRunLoop(seconds: settleSeconds)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        return (window, controller)
    }

    // MARK: - View tree queries

    func allSubviews(in root: NSView?) -> [NSView] {
        guard let root else { return [] }
        return [root] + root.subviews.flatMap { allSubviews(in: $0) }
    }

    func tableViews(in root: NSView?) -> [NSTableView] {
        allSubviews(in: root).compactMap { $0 as? NSTableView }
    }

    /// The main entries table: identified by its "Shortcut" column and at least four columns,
    /// so adding or removing a trailing column does not break the lookup.
    func entriesTableView(in root: NSView?) -> NSTableView? {
        tableViews(in: root).first {
            $0.tableColumns.contains(where: { $0.title == "Shortcut" }) && $0.tableColumns.count >= 4
        }
    }

    func isEffectivelyVisible(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let v = current {
            if v.isHidden || v.alphaValue <= 0.01 {
                return false
            }
            current = v.superview
        }
        return true
    }

    func textWidth(_ title: String) -> CGFloat {
        (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
    }

    func buttonBoundsFrames(in root: NSView?) -> [NSRect] {
        guard let root else { return [] }
        return allSubviews(in: root)
            .filter { String(describing: type(of: $0)) == "KeyViewProxy" && $0.frame.height >= 20 && $0.frame.width > 30 }
            .map { $0.convert($0.bounds, to: root) }
            .sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    func focusRingFrames(in root: NSView?) -> [NSRect] {
        guard let root else { return [] }
        return allSubviews(in: root)
            .filter { String(describing: type(of: $0)) == "_FocusRingView" }
            .map { $0.convert($0.bounds, to: root) }
            .sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    func recorderButtonFrame(in root: NSView?) throws -> NSRect {
        let frames = buttonBoundsFrames(in: root).filter { $0.width >= 150 && $0.height >= 22 }
        return try XCTUnwrap(frames.first, "Expected ShortcutRecorderView button frame in \(String(describing: root))")
    }

    /// Frame of the Omnibox "Key" filter button in `root` coordinates. Prefers the production
    /// `filter.key` accessibility identifier; falls back to scraping AppKit button proxies by size.
    func omniboxKeyFilterFrame(in root: NSView?) throws -> NSRect {
        if let frame = axElementFrame(identifier: "filter.key", inView: root) {
            return frame
        }
        let searchFrame: NSRect = if let searchField = allSubviews(in: root)
            .compactMap({ $0 as? NSSearchField })
            .first(where: { isEffectivelyVisible($0) }) {
            searchField.convert(searchField.bounds, to: root)
        } else {
            .zero
        }
        let frames = buttonBoundsFrames(in: root).filter {
            $0.width >= 68 && $0.width <= 84 && $0.height >= 20 && $0.minX >= searchFrame.maxX - 1
        }
        return try XCTUnwrap(frames.min(by: { $0.minX < $1.minX }), "Expected Omnibox Key filter button frame in \(String(describing: root))")
    }

    /// Frame of the Omnibox "+ Filter" menu button in `root` coordinates (`filter.menu` identifier,
    /// with the same size-based AppKit fallback as `omniboxKeyFilterFrame`).
    func omniboxFilterMenuFrame(in root: NSView?) throws -> NSRect {
        if let frame = axElementFrame(identifier: "filter.menu", inView: root) {
            return frame
        }
        let keyFrame = try omniboxKeyFilterFrame(in: root)
        let frames = buttonBoundsFrames(in: root).filter {
            $0.width >= 68 && $0.width <= 84
                && $0.height >= 20
                && $0.minX >= keyFrame.maxX - 1
                && abs($0.midY - keyFrame.midY) <= 4
        }
        return try XCTUnwrap(
            frames.min(by: { $0.minX < $1.minX }),
            "Expected Omnibox + Filter menu button frame in \(String(describing: root))"
        )
    }

    func horizontalDividerFrames(in root: NSView?) -> [NSRect] {
        guard let root else { return [] }
        return allSubviews(in: root)
            .filter { view in
                guard isEffectivelyVisible(view) else { return false }
                if let box = view as? NSBox, box.boxType == .separator {
                    return box.frame.width >= 100 && box.frame.height <= 4
                }
                return view.frame.width >= 120 && view.frame.height > 0 && view.frame.height <= 2.5
            }
            .map { $0.convert($0.bounds, to: root) }
    }

    // MARK: - Accessibility tree

    /// Resolves the AXUIElement for `window`, tagging it with a unique title when it has none.
    func accessibilityWindow(for window: NSWindow) -> AXUIElement? {
        let markerTitle = window.title.isEmpty ? "TestAXWindow-\(UUID().uuidString)" : window.title
        if window.title.isEmpty {
            window.title = markerTitle
        }
        let appAX = AXUIElementCreateApplication(getpid())
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appAX, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let axWindows = windowsRef as? [AXUIElement] else {
            return nil
        }
        return axWindows.first { axWin in
            var titleRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axWin, kAXTitleAttribute as CFString, &titleRef) == .success else { return false }
            return (titleRef as? String) == markerTitle
        }
    }

    /// Frame of an AX element in AppKit (bottom-left origin) screen coordinates.
    func axFrame(of element: AXUIElement) -> NSRect {
        let screenMaxY = NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 0
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        var pos = CGPoint.zero
        var size = CGSize.zero
        if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
           let posVal = posRef,
           CFGetTypeID(posVal) == AXValueGetTypeID() {
            AXValueGetValue(posVal as! AXValue, .cgPoint, &pos)
        }
        if AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
           let sizeVal = sizeRef,
           CFGetTypeID(sizeVal) == AXValueGetTypeID() {
            AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        }
        // Convert Quartz top-left screen coordinates to AppKit bottom-left screen coordinates.
        return NSRect(x: pos.x, y: screenMaxY - pos.y - size.height, width: size.width, height: size.height)
    }

    /// Every non-empty value/title/description string in the window's AX tree with its screen frame.
    func accessibilityTextValues(in window: NSWindow) -> [(text: String, frame: NSRect)] {
        guard let targetAXWindow = accessibilityWindow(for: window) else { return [] }
        var results: [(String, NSRect)] = []

        func walk(_ el: AXUIElement) {
            let frame = axFrame(of: el)
            for attr in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                var valRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, attr as CFString, &valRef) == .success,
                   let text = valRef as? String,
                   !text.isEmpty {
                    results.append((text, frame))
                }
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children {
                    walk(child)
                }
            }
        }

        walk(targetAXWindow)
        return results
    }

    /// Screen-coordinate frames of all AX elements whose `AXIdentifier` equals `identifier`.
    func axElementFrames(identifier: String, in window: NSWindow) -> [NSRect] {
        guard let targetAXWindow = accessibilityWindow(for: window) else { return [] }
        var results: [NSRect] = []

        func walk(_ el: AXUIElement) {
            var idRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXIdentifierAttribute as CFString, &idRef) == .success,
               (idRef as? String) == identifier {
                results.append(axFrame(of: el))
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children {
                    walk(child)
                }
            }
        }

        walk(targetAXWindow)
        return results
    }

    /// First AX element frame (screen coordinates) with the given accessibility identifier.
    func axElementFrame(identifier: String, in window: NSWindow) -> NSRect? {
        axElementFrames(identifier: identifier, in: window).first
    }

    /// Like `axElementFrame(identifier:in:)`, but expressed in `root`'s coordinate space so values
    /// are comparable with frames gathered from the NSView tree.
    func axElementFrame(identifier: String, inView root: NSView?) -> NSRect? {
        guard let root, let window = root.window,
              let screenFrame = axElementFrame(identifier: identifier, in: window) else { return nil }
        return root.convert(window.convertFromScreen(screenFrame), from: nil)
    }
}
