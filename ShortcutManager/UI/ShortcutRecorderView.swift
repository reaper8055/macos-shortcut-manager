import AppKit
import SwiftUI

/// Interactive control for capturing a `KeyCombo` directly from the keyboard,
/// with optional inline feedback or decoupled footer feedback via `ShortcutRecorderFeedbackView`.
struct ShortcutRecorderView: View {
    enum ClearButtonPlacement: Sendable {
        case leading
        case trailing
    }

    @Environment(ShortcutStore.self) private var store
    @Binding var combo: KeyCombo?
    var conflictScope: String? = nil
    var excludingEntryID: String? = nil
    var requireModifier: Bool = true
    var allowFunctionModifier: Bool = true
    var showConflicts: Bool = true
    var showReservedHint: Bool = true
    var showInlineFeedback: Bool = true
    var clearButtonPlacement: ClearButtonPlacement = .trailing
    var minButtonWidth: CGFloat = 168
    var session: RecorderSession? = nil
    var accessibilityLabel: String = "Shortcut recorder"
    var onChange: ((KeyCombo?) -> Void)? = nil
    var isValidCombo: ((KeyCombo) -> String?)? = nil

    @State private var ownedSession = RecorderSession()
    @FocusState private var isRecorderButtonFocused: Bool

    private var activeSession: RecorderSession {
        session ?? ownedSession
    }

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
        if activeSession.isRecording { return "Press shortcut…" }
        return combo?.displayString ?? "Record Shortcut"
    }

    var body: some View {
        Group {
            if showInlineFeedback {
                VStack(alignment: .leading, spacing: 6) {
                    controlRow
                    ShortcutRecorderFeedbackView(
                        combo: combo,
                        session: activeSession,
                        conflictScope: conflictScope,
                        excludingEntryID: excludingEntryID,
                        showConflicts: showConflicts,
                        showReservedHint: showReservedHint
                    )
                }
            } else {
                controlRow
            }
        }
        .onChange(of: conflicts.map(\.id)) { oldIDs, newIDs in
            guard !newIDs.isEmpty, newIDs != oldIDs else { return }
            let summary = conflicts.map { "\($0.title) (\($0.category))" }.joined(separator: ", ")
            RecorderSession.postAnnouncement(
                "Shortcut conflicts with \(summary)",
                window: activeSession.anchorBox.view?.window
            )
        }
        .onChange(of: store.activeRecorderID) { _, activeID in
            if activeSession.isRecording && activeID != activeSession.recorderID {
                activeSession.stop(store: store)
            }
        }
        .onChange(of: excludingEntryID) { _, _ in
            activeSession.stop(store: store)
            activeSession.clearValidation()
        }
        .onDisappear {
            activeSession.stop(store: store)
        }
    }

    private var controlRow: some View {
        HStack(spacing: 8) {
            if clearButtonPlacement == .leading, combo != nil {
                clearButton
            }
            recorderButton
            if clearButtonPlacement == .trailing, combo != nil {
                clearButton
            }
        }
    }

    private var recorderButton: some View {
        Button {
            let willStart = !activeSession.isRecording
            activeSession.toggle(store: store, interpreter: interpreter) { updated in
                combo = updated
                onChange?(updated)
            }
            if willStart && activeSession.isRecording {
                isRecorderButtonFocused = true
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: activeSession.isRecording ? "record.circle.fill" : "keyboard")
                    .foregroundStyle(activeSession.isRecording ? .red : .secondary)
                    .frame(width: 18, alignment: .center)
                    .accessibilityHidden(true)
                Text(labelText)
                    .lineLimit(1)
                    .font(.system(.body, design: combo != nil && !activeSession.isRecording ? .monospaced : .default))
                    .foregroundStyle(activeSession.isRecording ? .primary : (combo == nil ? .secondary : .primary))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(minWidth: minButtonWidth, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(activeSession.isRecording ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        activeSession.isRecording || isRecorderButtonFocused
                            ? Color.accentColor
                            : Color.secondary.opacity(0.3),
                        lineWidth: activeSession.isRecording || isRecorderButtonFocused ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .focused($isRecorderButtonFocused)
        .background(RecorderAnchorView(anchorBox: activeSession.anchorBox))
        .help("Click to record a shortcut. Press Escape or Return to cancel, or Delete to clear. OS-reserved shortcuts (e.g., ⌘Space, ⌘Tab, ⌥⌘⎋) are intercepted by macOS before reaching local monitors.")
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(activeSession.isRecording ? "Recording" : (combo?.displayString ?? "None"))
        .accessibilityHint("Activate to record a key combination. Press Escape or Return to cancel, or Delete to clear. OS-reserved shortcuts such as Command-Space, Command-Tab, or Option-Command-Escape are intercepted by macOS.")
    }

    private var clearButton: some View {
        Button {
            activeSession.stop(store: store)
            activeSession.clearValidation()
            combo = nil
            onChange?(nil)
            RecorderSession.postAnnouncement("Shortcut cleared", window: activeSession.anchorBox.view?.window)
        } label: {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
                .padding(4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Clear shortcut")
        .accessibilityLabel("Clear shortcut")
    }
}

/// Full-width feedback view for `ShortcutRecorderView` (recording hint, validation errors, and conflicts)
/// designed to sit cleanly below its recorder control inside the same `Form` row `VStack`.
struct ShortcutRecorderFeedbackView: View {
    @Environment(ShortcutStore.self) private var store
    let combo: KeyCombo?
    let session: RecorderSession
    var conflictScope: String? = nil
    var excludingEntryID: String? = nil
    var showConflicts: Bool = true
    var showReservedHint: Bool = true

    private var conflicts: [ShortcutEntry] {
        guard showConflicts, let combo else { return [] }
        return store.conflicts(for: combo, scope: conflictScope, excluding: excludingEntryID)
    }

    var body: some View {
        let hasHint = session.isRecording && showReservedHint
        let hasValidation = session.validationMessage != nil
        let hasWarning = hasValidation || !conflicts.isEmpty
        if hasHint || hasWarning {
            VStack(alignment: .leading, spacing: 4) {
                if hasHint {
                    Text("OS-reserved shortcuts (e.g., ⌘Space, ⌘Tab, ⌥⌘⎋) are intercepted by macOS.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let validationMessage = session.validationMessage {
                    FormCalloutLine(
                        systemImage: "info.circle",
                        color: .orange,
                        message: validationMessage
                    )
                }

                if !conflicts.isEmpty {
                    ForEach(conflicts) { entry in
                        FormCalloutLine(
                            systemImage: "exclamationmark.triangle.fill",
                            color: .orange,
                            message: "Conflicts with \(entry.source.kindName): “\(entry.title)” (\(entry.category))"
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                hasWarning ? Color.orange.opacity(0.10) : Color.secondary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 6)
            )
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
