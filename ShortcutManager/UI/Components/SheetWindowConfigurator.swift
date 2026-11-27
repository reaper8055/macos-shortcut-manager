import AppKit
import SwiftUI

/// Configures the hosting sheet `NSWindow` to be edge-resizable, bounded by `minSize`/`maxSize`,
/// and smoothly resized when `layoutKey` changes while preserving any larger user-dragged size.
@MainActor
struct SheetWindowConfigurator: NSViewRepresentable {
    let minSize: NSSize
    let idealSize: NSSize
    var maxSize: NSSize = NSSize(width: 1400, height: 1200)
    let layoutKey: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> ConfiguratorNSView {
        let view = ConfiguratorNSView()
        view.onAttach = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.scheduleApply(for: view)
        }
        return view
    }

    func updateNSView(_ nsView: ConfiguratorNSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.targetMinSize = minSize
        coordinator.targetIdealSize = idealSize
        coordinator.targetMaxSize = maxSize
        coordinator.targetLayoutKey = layoutKey
        nsView.onAttach = { [weak coordinator, weak nsView] in
            guard let coordinator, let nsView else { return }
            coordinator.scheduleApply(for: nsView)
        }
        coordinator.scheduleApply(for: nsView)
    }

    static func dismantleNSView(_ nsView: ConfiguratorNSView, coordinator: Coordinator) {
        nsView.onAttach = nil
        coordinator.teardown()
    }

    @MainActor
    final class ConfiguratorNSView: NSView {
        var onAttach: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onAttach?()
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var targetMinSize = NSSize(width: 480, height: 360)
        var targetIdealSize = NSSize(width: 540, height: 420)
        var targetMaxSize = NSSize(width: 1400, height: 1200)
        var targetLayoutKey = ""

        private weak var observedWindow: NSWindow?
        private weak var pendingView: NSView?
        private var lastLayoutKey: String?
        private var lastProgrammaticContentSize: NSSize?
        private var userDraggedWidth: CGFloat?
        private var userDraggedHeight: CGFloat?
        private var isApplyingProgrammaticFrame = false
        private var scheduleGeneration = 0
        private var liveResizeEndObserver: NSObjectProtocol?
        private var becameKeyObserver: NSObjectProtocol?

        func teardown() {
            scheduleGeneration &+= 1
            pendingView = nil
            removeObservers()
            observedWindow = nil
        }

        private func removeObservers() {
            if let liveResizeEndObserver {
                NotificationCenter.default.removeObserver(liveResizeEndObserver)
                self.liveResizeEndObserver = nil
            }
            if let becameKeyObserver {
                NotificationCenter.default.removeObserver(becameKeyObserver)
                self.becameKeyObserver = nil
            }
        }

        func scheduleApply(for view: NSView) {
            scheduleGeneration &+= 1
            let generation = scheduleGeneration
            pendingView = view
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.scheduleGeneration == generation, let view = self.pendingView else { return }
                    self.applyIfReady(for: view)
                }
            }
        }

        private func attachObservers(to window: NSWindow, view: NSView) {
            guard observedWindow !== window else { return }
            removeObservers()
            observedWindow = window
            lastLayoutKey = nil
            userDraggedWidth = nil
            userDraggedHeight = nil
            lastProgrammaticContentSize = window.contentRect(forFrameRect: window.frame).size

            liveResizeEndObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didEndLiveResizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let win = self.observedWindow else { return }
                    guard !self.isApplyingProgrammaticFrame else { return }
                    let current = win.contentRect(forFrameRect: win.frame).size
                    let baseline = self.lastProgrammaticContentSize ?? current
                    self.userDraggedWidth = current.width > baseline.width + 2 ? current.width : nil
                    self.userDraggedHeight = current.height > baseline.height + 2 ? current.height : nil
                }
            }

            becameKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self, weak view] _ in
                MainActor.assumeIsolated {
                    guard let self, let view else { return }
                    self.applyIfReady(for: view)
                }
            }
        }

        private func applyIfReady(for view: NSView) {
            guard let window = view.window else { return }
            attachObservers(to: window, view: view)
            guard window.isVisible else { return }

            if !window.styleMask.contains(.resizable) {
                window.styleMask.insert(.resizable)
            }
            if window.minSize != targetMinSize {
                window.minSize = targetMinSize
            }
            if window.maxSize != targetMaxSize {
                window.maxSize = targetMaxSize
            }

            let currentContent = window.contentRect(forFrameRect: window.frame).size
            if lastLayoutKey == nil {
                lastLayoutKey = targetLayoutKey
                if currentContent.width < targetMinSize.width - 1 || currentContent.height < targetMinSize.height - 1 {
                    let expanded = NSSize(
                        width: max(currentContent.width, targetIdealSize.width, targetMinSize.width),
                        height: max(currentContent.height, targetIdealSize.height, targetMinSize.height)
                    )
                    resizeWindow(window, toContentSize: expanded, animate: false)
                } else {
                    lastProgrammaticContentSize = currentContent
                }
                return
            }

            guard lastLayoutKey != targetLayoutKey else { return }
            lastLayoutKey = targetLayoutKey

            let desiredWidth = min(
                targetMaxSize.width,
                max(targetIdealSize.width, targetMinSize.width, userDraggedWidth ?? 0)
            )
            let desiredHeight = min(
                targetMaxSize.height,
                max(targetIdealSize.height, targetMinSize.height, userDraggedHeight ?? 0)
            )
            let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            resizeWindow(window, toContentSize: NSSize(width: desiredWidth, height: desiredHeight), animate: animate)
        }

        private func resizeWindow(_ window: NSWindow, toContentSize contentSize: NSSize, animate: Bool) {
            let currentFrame = window.frame
            var targetFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize)).size
            var originX = currentFrame.midX - targetFrameSize.width / 2
            var originY = currentFrame.maxY - targetFrameSize.height

            if let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame {
                targetFrameSize.width = min(targetFrameSize.width, visibleFrame.width)
                targetFrameSize.height = min(targetFrameSize.height, visibleFrame.height)
                originX = currentFrame.midX - targetFrameSize.width / 2
                originY = currentFrame.maxY - targetFrameSize.height
                originX = min(max(originX, visibleFrame.minX), visibleFrame.maxX - targetFrameSize.width)
                originY = min(max(originY, visibleFrame.minY), visibleFrame.maxY - targetFrameSize.height)
            }

            let finalFrame = NSRect(origin: NSPoint(x: originX, y: originY), size: targetFrameSize)
            lastProgrammaticContentSize = window.contentRect(forFrameRect: finalFrame).size

            guard abs(finalFrame.width - currentFrame.width) > 1 || abs(finalFrame.height - currentFrame.height) > 1 else {
                return
            }

            isApplyingProgrammaticFrame = true
            defer { isApplyingProgrammaticFrame = false }
            window.setFrame(finalFrame, display: true, animate: animate)
        }
    }
}
