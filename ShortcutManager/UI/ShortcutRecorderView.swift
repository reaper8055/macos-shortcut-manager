import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Interactive control for capturing a `KeyCombo` directly from the keyboard,
/// with live conflict warnings and a Clear button.
struct ShortcutRecorderView: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var combo: KeyCombo?
    var conflictScope: String? = nil
    var excludingEntryID: String? = nil
    var requireModifier: Bool = true
    var allowFunctionModifier: Bool = true
    var showConflicts: Bool = true
    var accessibilityLabel: String = "Shortcut recorder"
    var onChange: ((KeyCombo?) -> Void)? = nil
    var isValidCombo: ((KeyCombo) -> String?)? = nil

    @State private var recorderID = UUID()
    @State private var isRecording = false
    @State private var keyMonitor: Any?
    @State private var mouseMonitor: Any?
    @State private var resignObserver: NSObjectProtocol?
    @State private var anchorBox = AnchorBox()
    @State private var validationMessage: String?

    private var conflicts: [ShortcutEntry] {
        guard showConflicts, let combo else { return [] }
        return store.conflicts(for: combo, scope: conflictScope, excluding: excludingEntryID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    toggleRecording()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isRecording ? "record.circle.fill" : "keyboard")
                            .foregroundStyle(isRecording ? .red : .secondary)
                            .accessibilityHidden(true)
                        Text(labelText)
                            .font(.system(.body, design: combo != nil && !isRecording ? .monospaced : .default))
                            .foregroundStyle(isRecording ? .primary : (combo == nil ? .secondary : .primary))
                    }
                    .frame(minWidth: 150, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isRecording ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(isRecording ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .background(RecorderAnchorView(anchorBox: anchorBox))
                .help("Click to record a shortcut. OS-reserved shortcuts (e.g., ⌘Space, ⌘Tab) are intercepted by macOS before reaching local monitors.")
                .accessibilityLabel(accessibilityLabel)
                .accessibilityValue(isRecording ? "Recording" : (combo?.displayString ?? "None"))
                .accessibilityHint("Activate to record a key combination. Press Escape to cancel, or Delete to clear. OS-reserved shortcuts such as Command-Space or Command-Tab are intercepted by macOS.")

                if combo != nil {
                    Button {
                        stopRecording()
                        combo = nil
                        validationMessage = nil
                        onChange?(nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear shortcut")
                    .accessibilityLabel("Clear shortcut")
                }
            }

            if isRecording {
                Text("OS-reserved shortcuts (e.g., ⌘Space, ⌘Tab) are intercepted by macOS.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let validationMessage {
                Label(validationMessage, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(conflicts) { entry in
                        Label("Conflicts with \(entry.source.kindName): “\(entry.title)” (\(entry.category))",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .onChange(of: store.activeRecorderID) { _, activeID in
            if isRecording && activeID != recorderID {
                stopRecording()
            }
        }
        .onChange(of: excludingEntryID) { _, _ in
            stopRecording()
            validationMessage = nil
        }
        .onDisappear { stopRecording() }
    }

    private var labelText: String {
        if isRecording { return "Type shortcut… (Esc to cancel)" }
        return combo?.displayString ?? "Record Shortcut"
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        guard !isRecording else { return }
        validationMessage = nil
        isRecording = true
        store.beginRecording(recorderID)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            handleKeyEvent(event)
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            if let anchorView = anchorBox.view, event.window === anchorView.window {
                let pt = anchorView.convert(event.locationInWindow, from: nil)
                if anchorView.bounds.contains(pt) {
                    return event
                }
            }
            if event.type == .leftMouseDown,
               RecorderRegistry.shared.containsOtherRecorder(at: event.locationInWindow, in: event.window, excluding: anchorBox.view) {
                // Hand off cleanly after button tracking finishes without re-enabling Carbon hotkeys in between.
                let capturedID = recorderID
                RunLoop.main.perform(inModes: [.default]) {
                    MainActor.assumeIsolated {
                        if store.activeRecorderID == capturedID {
                            stopRecording()
                        }
                    }
                }
                return event
            }
            stopRecording()
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { stopRecording() }
        }
    }

    private func stopRecording() {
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
        if isRecording {
            isRecording = false
            store.endRecording(recorderID)
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        guard store.activeRecorderID == recorderID else {
            stopRecording()
            return event
        }
        guard !event.isARepeat else { return nil }

        var mods = Modifiers(eventFlags: event.modifierFlags)
        if !allowFunctionModifier {
            mods.remove(.function)
        }
        let keyCode = event.keyCode

        // Bare Escape cancels recording; bare Delete/Backspace clears the shortcut.
        if mods.isEmpty && keyCode == UInt16(kVK_Escape) {
            stopRecording()
            return nil
        }
        if mods.isEmpty && (keyCode == UInt16(kVK_Delete) || keyCode == UInt16(kVK_ForwardDelete)) {
            stopRecording()
            combo = nil
            validationMessage = nil
            onChange?(nil)
            return nil
        }

        // When modifiers are optional, let bare Tab/Return/KeypadEnter pass through for focus/form submission.
        if !requireModifier && mods.isEmpty &&
            (keyCode == UInt16(kVK_Tab) || keyCode == UInt16(kVK_Return) || keyCode == UInt16(kVK_ANSI_KeypadEnter)) {
            stopRecording()
            return event
        }

        let candidate = KeyCombo(keyCode: keyCode, modifiers: mods)
        if requireModifier && !candidate.isValidHotkey {
            validationMessage = "Include at least ⌘, ⌥, or ⌃ (or use F1–F20)."
            NSSound.beep()
            return nil
        }
        if let customError = isValidCombo?(candidate) {
            validationMessage = customError
            NSSound.beep()
            return nil
        }

        validationMessage = nil
        stopRecording()
        combo = candidate
        onChange?(candidate)
        return nil
    }
}

private final class AnchorBox {
    weak var view: NSView?
}

@MainActor
private final class RecorderRegistry {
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

private struct RecorderAnchorView: NSViewRepresentable {
    let anchorBox: AnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        anchorBox.view = view
        RecorderRegistry.shared.register(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if anchorBox.view !== nsView {
            anchorBox.view = nsView
        }
        RecorderRegistry.shared.register(nsView)
    }
}
