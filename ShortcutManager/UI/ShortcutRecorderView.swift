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
    var onChange: ((KeyCombo?) -> Void)? = nil

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var validationMessage: String?

    private var conflicts: [ShortcutEntry] {
        guard let combo else { return [] }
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
                }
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
        store.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            handleKeyEvent(event)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isRecording {
            isRecording = false
            store.isRecording = false
        }
    }

    private func handleKeyEvent(_ event: NSEvent) {
        let mods = Modifiers(eventFlags: event.modifierFlags)
        let keyCode = event.keyCode

        // Bare Escape cancels recording; bare Delete/Backspace clears the shortcut.
        if mods.isEmpty && keyCode == UInt16(kVK_Escape) {
            stopRecording()
            return
        }
        if mods.isEmpty && (keyCode == UInt16(kVK_Delete) || keyCode == UInt16(kVK_ForwardDelete)) {
            stopRecording()
            combo = nil
            onChange?(nil)
            return
        }

        let candidate = KeyCombo(keyCode: keyCode, modifiers: mods)
        if requireModifier && !candidate.isValidHotkey {
            validationMessage = "Include at least ⌘, ⌥, or ⌃ (or use F1–F20)."
            NSSound.beep()
            return
        }

        validationMessage = nil
        stopRecording()
        combo = candidate
        onChange?(candidate)
    }
}
