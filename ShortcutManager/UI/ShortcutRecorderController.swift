import AppKit
import Carbon.HIToolbox
import Observation

/// Pure representation of a key-down event for shortcut recording.
struct KeyEventInput: Equatable, Sendable {
    let keyCode: UInt16
    let modifiers: Modifiers
    let isRepeat: Bool

    init(keyCode: UInt16, modifiers: Modifiers, isRepeat: Bool = false) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }

    init(event: NSEvent) {
        self.init(
            keyCode: event.keyCode,
            modifiers: Modifiers(eventFlags: event.modifierFlags),
            isRepeat: event.isARepeat
        )
    }
}

/// Outcome of interpreting a key-down event while a shortcut recorder is active.
enum KeyEventOutcome: Equatable, Sendable {
    /// Ignore key repeat events without altering recording state.
    case ignoreRepeat
    /// Cancel recording without modifying the current combo.
    case cancel
    /// Clear the shortcut and stop recording.
    case clear
    /// Stop recording and allow the event to propagate for focus navigation or form submission.
    case passThrough
    /// Reject the key combination with a validation error while keeping recording active.
    case invalid(String)
    /// Capture the valid key combination and stop recording.
    case capture(KeyCombo)
}

/// Pure, testable rules for translating key events during shortcut recording.
struct KeyEventInterpreter {
    static let missingModifierMessage = "Include at least ⌘, ⌥, or ⌃ (or use F1–F20)."

    var requireModifier: Bool = true
    var allowFunctionModifier: Bool = true
    var isValidCombo: ((KeyCombo) -> String?)? = nil

    func interpret(_ input: KeyEventInput) -> KeyEventOutcome {
        guard !input.isRepeat else {
            return .ignoreRepeat
        }

        let rawModifiersEmpty = input.modifiers.isEmpty
        var mods = input.modifiers
        if !allowFunctionModifier {
            mods.remove(.function)
        }
        let keyCode = input.keyCode

        // Bare Escape, Return, and KeypadEnter cancel recording; bare Delete/ForwardDelete clears the shortcut.
        if rawModifiersEmpty && (keyCode == UInt16(kVK_Escape) || keyCode == UInt16(kVK_Return) || keyCode == UInt16(kVK_ANSI_KeypadEnter)) {
            return .cancel
        }
        if rawModifiersEmpty && (keyCode == UInt16(kVK_Delete) || keyCode == UInt16(kVK_ForwardDelete)) {
            return .clear
        }

        // Always allow bare Tab and ⇧Tab to pass through for keyboard focus navigation.
        if (rawModifiersEmpty || input.modifiers == [.shift]) && keyCode == UInt16(kVK_Tab) {
            return .passThrough
        }

        let candidate = KeyCombo(keyCode: keyCode, modifiers: mods)
        if requireModifier && !candidate.isValidHotkey {
            return .invalid(Self.missingModifierMessage)
        }
        if let customError = isValidCombo?(candidate) {
            return .invalid(customError)
        }

        return .capture(candidate)
    }
}

final class RecorderAnchorBox {
    weak var view: NSView?
}

@MainActor
final class RecorderRegistry {
    static let shared = RecorderRegistry()
    private let anchors = NSHashTable<NSView>.weakObjects()

    func register(_ view: NSView) {
        if !anchors.contains(view) {
            anchors.add(view)
        }
    }

    func containsOtherRecorder(at windowPoint: NSPoint, in window: NSWindow?, excluding current: NSView?) -> Bool {
        guard let window else { return false }
        for view in anchors.allObjects where view !== current && view.window === window && !view.isHiddenOrHasHiddenAncestor {
            let pt = view.convert(windowPoint, from: nil)
            if view.bounds.contains(pt) {
                return true
            }
        }
        return false
    }
}

/// Manages the active recording lifecycle, local AppKit event monitors, and validation state for a recorder control.
@MainActor
@Observable
final class RecorderSession {
    let recorderID = UUID()
    private(set) var isRecording = false
    private(set) var validationMessage: String?
    let anchorBox = RecorderAnchorBox()

    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var mouseMonitor: Any?
    @ObservationIgnored private var resignObserver: NSObjectProtocol?
    @ObservationIgnored private var windowResignObserver: NSObjectProtocol?

    static func postAnnouncement(_ message: String, window: NSWindow? = nil) {
        guard !message.isEmpty, let element: Any = window ?? NSApp else { return }
        NSAccessibility.post(
            element: element,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    static func resignTextEditorIfNeeded(in window: NSWindow?) {
        if let window, window.firstResponder is NSTextView {
            window.makeFirstResponder(nil)
        }
    }

    func clearValidation() {
        validationMessage = nil
    }

    func toggle(
        store: ShortcutStore,
        interpreter: KeyEventInterpreter,
        onCommit: @escaping (KeyCombo?) -> Void
    ) {
        if isRecording {
            stop(store: store)
        } else {
            start(store: store, interpreter: interpreter, onCommit: onCommit)
        }
    }

    func start(
        store: ShortcutStore,
        interpreter: KeyEventInterpreter,
        onCommit: @escaping (KeyCombo?) -> Void
    ) {
        guard !isRecording else { return }
        validationMessage = nil
        Self.resignTextEditorIfNeeded(in: anchorBox.view?.window)
        isRecording = true
        store.beginRecording(recorderID)
        Self.postAnnouncement(
            "Recording shortcut. Press a key combination, Escape or Return to cancel, or Delete to clear.",
            window: anchorBox.view?.window
        )

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self, weak store] event in
            guard let self, let store else { return event }
            guard store.activeRecorderID == self.recorderID else {
                self.stop(store: store)
                return event
            }
            if let anchorWindow = self.anchorBox.view?.window, let eventWindow = event.window, eventWindow !== anchorWindow {
                return event
            }
            let input = KeyEventInput(event: event)
            let consumed = self.handleKeyInput(
                input,
                store: store,
                interpreter: interpreter,
                onCommit: onCommit
            )
            return consumed ? nil : event
        }

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self, weak store] event in
            guard let self, let store else { return event }
            if let anchorView = self.anchorBox.view, event.window === anchorView.window {
                let pt = anchorView.convert(event.locationInWindow, from: nil)
                if anchorView.bounds.contains(pt) {
                    return event
                }
            }
            if event.type == .leftMouseDown,
               RecorderRegistry.shared.containsOtherRecorder(at: event.locationInWindow, in: event.window, excluding: self.anchorBox.view) {
                // Hand off cleanly after button tracking finishes without re-enabling Carbon hotkeys in between.
                let capturedID = self.recorderID
                RunLoop.main.perform(inModes: [.default]) { [weak self, weak store] in
                    MainActor.assumeIsolated {
                        guard let self, let store else { return }
                        if store.activeRecorderID == capturedID {
                            self.stop(store: store)
                        }
                    }
                }
                return event
            }
            self.stop(store: store)
            return event
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self, weak store] _ in
            MainActor.assumeIsolated {
                guard let self, let store else { return }
                self.stop(store: store)
            }
        }

        if let window = anchorBox.view?.window {
            windowResignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self, weak store] _ in
                MainActor.assumeIsolated {
                    guard let self, let store else { return }
                    self.stop(store: store)
                }
            }
        }
    }

    func stop(store: ShortcutStore) {
        validationMessage = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        if let windowResignObserver {
            NotificationCenter.default.removeObserver(windowResignObserver)
            self.windowResignObserver = nil
        }
        if isRecording {
            isRecording = false
            store.endRecording(recorderID)
        }
    }

    @discardableResult
    func handleKeyInput(
        _ input: KeyEventInput,
        store: ShortcutStore,
        interpreter: KeyEventInterpreter,
        beep: () -> Void = { NSSound.beep() },
        onCommit: (KeyCombo?) -> Void
    ) -> Bool {
        let outcome = interpreter.interpret(input)
        return applyOutcome(outcome, store: store, beep: beep, onCommit: onCommit)
    }

    @discardableResult
    func applyOutcome(
        _ outcome: KeyEventOutcome,
        store: ShortcutStore,
        beep: () -> Void = { NSSound.beep() },
        onCommit: (KeyCombo?) -> Void
    ) -> Bool {
        switch outcome {
        case .ignoreRepeat:
            return true
        case .cancel:
            validationMessage = nil
            stop(store: store)
            Self.postAnnouncement("Shortcut recording cancelled", window: anchorBox.view?.window)
            return true
        case .clear:
            stop(store: store)
            validationMessage = nil
            onCommit(nil)
            Self.postAnnouncement("Shortcut cleared", window: anchorBox.view?.window)
            return true
        case .passThrough:
            stop(store: store)
            return false
        case .invalid(let message):
            validationMessage = message
            Self.postAnnouncement(message, window: anchorBox.view?.window)
            beep()
            return true
        case .capture(let captured):
            validationMessage = nil
            stop(store: store)
            onCommit(captured)
            Self.postAnnouncement("Shortcut set to \(captured.displayString)", window: anchorBox.view?.window)
            return true
        }
    }
}
