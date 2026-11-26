import AppKit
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
    var showReservedHint: Bool = true
    var accessibilityLabel: String = "Shortcut recorder"
    var onChange: ((KeyCombo?) -> Void)? = nil
    var isValidCombo: ((KeyCombo) -> String?)? = nil

    @State private var session = RecorderSession()
    @FocusState private var isRecorderButtonFocused: Bool

    private var interpreter: KeyEventInterpreter {
        KeyEventInterpreter(
            requireModifier: requireModifier,
            allowFunctionModifier: allowFunctionModifier,
            isValidCombo: isValidCombo
        )
    }

    private var conflicts: [ShortcutEntry] {
        guard showConflicts, let combo else { return [] }
        return store.conflicts(for: combo, scope: conflictScope, excluding: excludingEntryID)
    }

    private var labelText: String {
        if session.isRecording { return "Press shortcut…" }
        return combo?.displayString ?? "Record Shortcut"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    let willStart = !session.isRecording
                    session.toggle(store: store, interpreter: interpreter) { updated in
                        combo = updated
                        onChange?(updated)
                    }
                    if willStart && session.isRecording {
                        isRecorderButtonFocused = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: session.isRecording ? "record.circle.fill" : "keyboard")
                            .foregroundStyle(session.isRecording ? .red : .secondary)
                            .accessibilityHidden(true)
                        Text(labelText)
                            .lineLimit(1)
                            .font(.system(.body, design: combo != nil && !session.isRecording ? .monospaced : .default))
                            .foregroundStyle(session.isRecording ? .primary : (combo == nil ? .secondary : .primary))
                    }
                    .frame(minWidth: 150, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(session.isRecording ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                session.isRecording || isRecorderButtonFocused
                                    ? Color.accentColor
                                    : Color.secondary.opacity(0.3),
                                lineWidth: session.isRecording || isRecorderButtonFocused ? 2 : 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .focused($isRecorderButtonFocused)
                .background(RecorderAnchorView(anchorBox: session.anchorBox))
                .help("Click to record a shortcut. Press Escape or Return to cancel, or Delete to clear. OS-reserved shortcuts (e.g., ⌘Space, ⌘Tab, ⌥⌘⎋) are intercepted by macOS before reaching local monitors.")
                .accessibilityLabel(accessibilityLabel)
                .accessibilityValue(session.isRecording ? "Recording" : (combo?.displayString ?? "None"))
                .accessibilityHint("Activate to record a key combination. Press Escape or Return to cancel, or Delete to clear. OS-reserved shortcuts such as Command-Space, Command-Tab, or Option-Command-Escape are intercepted by macOS.")

                if combo != nil {
                    Button {
                        session.stop(store: store)
                        session.clearValidation()
                        combo = nil
                        onChange?(nil)
                        RecorderSession.postAnnouncement("Shortcut cleared", window: session.anchorBox.view?.window)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .help("Clear shortcut")
                    .accessibilityLabel("Clear shortcut")
                }
            }

            if session.isRecording && showReservedHint {
                Text("OS-reserved shortcuts (e.g., ⌘Space, ⌘Tab, ⌥⌘⎋) are intercepted by macOS.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let validationMessage = session.validationMessage {
                Label(validationMessage, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(conflicts) { entry in
                        Label("Conflicts with \(entry.source.kindName): “\(entry.title)” (\(entry.category))",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .onChange(of: conflicts.map(\.id)) { oldIDs, newIDs in
            guard !newIDs.isEmpty, newIDs != oldIDs else { return }
            let summary = conflicts.map { "\($0.title) (\($0.category))" }.joined(separator: ", ")
            RecorderSession.postAnnouncement(
                "Shortcut conflicts with \(summary)",
                window: session.anchorBox.view?.window
            )
        }
        .onChange(of: store.activeRecorderID) { _, activeID in
            if session.isRecording && activeID != session.recorderID {
                session.stop(store: store)
            }
        }
        .onChange(of: excludingEntryID) { _, _ in
            session.stop(store: store)
            session.clearValidation()
        }
        .onDisappear {
            session.stop(store: store)
        }
    }
}

private struct RecorderAnchorView: NSViewRepresentable {
    let anchorBox: RecorderAnchorBox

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

#if DEBUG
#Preview("Shortcut Recorder") {
    ShortcutRecorderView(combo: .constant(PreviewFixtures.sampleCustomHotkey.combo))
        .environment(PreviewFixtures.makeStore())
        .padding()
}
#endif
