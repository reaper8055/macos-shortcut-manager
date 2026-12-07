import SwiftUI

struct SystemShortcutDetailView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(\.undoManager) private var undoManager
    let entry: ShortcutEntry
    var recorderSession: RecorderSession? = nil

    @State private var combo: KeyCombo?
    @State private var isEnabled: Bool
    @State private var presentedError: PresentableError?
    @State private var ownedRecorderSession = RecorderSession()

    private var activeRecorderSession: RecorderSession {
        recorderSession ?? ownedRecorderSession
    }

    private var effectiveUndoManager: UndoManager? {
        store.undoManager ?? undoManager
    }

    init(entry: ShortcutEntry, recorderSession: RecorderSession? = nil) {
        self.entry = entry
        self.recorderSession = recorderSession
        _combo = State(initialValue: entry.combo)
        _isEnabled = State(initialValue: entry.isEnabled)
    }

    private var systemID: Int? {
        if case .system(let id) = entry.source { return id }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DetailHeader(
                kindLabel: "System Shortcut",
                systemImage: "apple.logo",
                title: entry.title,
                subtitle: entry.category
            )
            .padding(20)

            Divider()

            if entry.isReadOnly {
                Label("This shortcut uses a system-specific format that cannot be edited here.",
                      systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(20)
                if let systemID {
                    symbolicIDRow(systemID)
                        .padding(.horizontal, 20)
                }
                Spacer(minLength: 0)
            } else if let id = systemID {
                Form {
                    Section {
                        Toggle("Enabled", isOn: Binding(
                            get: { isEnabled },
                            set: { newValue in
                                guard newValue != isEnabled else { return }
                                isEnabled = newValue
                                do {
                                    try store.setSystemEnabled(
                                        id: id,
                                        enabled: newValue,
                                        undoManager: effectiveUndoManager
                                    )
                                } catch {
                                    syncFromEntry()
                                    presentedError = PresentableError(error)
                                }
                            }
                        ))

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .center, spacing: 12) {
                                Text("Key Combination")
                                Spacer(minLength: 12)
                                ShortcutRecorderView(
                                    combo: $combo,
                                    conflictScope: nil,
                                    excludingEntryID: entry.id,
                                    requireModifier: false,
                                    showConflicts: isEnabled,
                                    showInlineFeedback: false,
                                    clearButtonPlacement: .leading,
                                    session: activeRecorderSession
                                ) { newCombo in
                                    do {
                                        try store.setSystemShortcut(
                                            id: id,
                                            combo: newCombo,
                                            enabled: isEnabled,
                                            undoManager: effectiveUndoManager
                                        )
                                    } catch {
                                        syncFromEntry()
                                        presentedError = PresentableError(error)
                                    }
                                }
                            }

                            ShortcutRecorderFeedbackView(
                                combo: combo,
                                session: activeRecorderSession,
                                conflictScope: nil,
                                excludingEntryID: entry.id,
                                showConflicts: isEnabled
                            )
                        }

                        if let defaultCombo = entry.defaultCombo {
                            LabeledContent("macOS Default") {
                                Text(defaultCombo.displayString)
                                    .font(.system(.body, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        symbolicIDRow(id)
                    }

                    if entry.isCustomized {
                        Section {
                            Button("Reset to macOS Default") {
                                do {
                                    try store.resetSystemShortcut(id: id, undoManager: effectiveUndoManager)
                                } catch {
                                    syncFromEntry()
                                    presentedError = PresentableError(error)
                                }
                            }
                            .fixedSize()
                        } footer: {
                            Text("Currently customized in com.apple.symbolichotkeys")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .onAppear { syncFromEntry() }
        .onChange(of: entry) { _, _ in syncFromEntry() }
        .errorAlert($presentedError)
    }

    /// Low-emphasis info row for the `com.apple.symbolichotkeys` identifier.
    private func symbolicIDRow(_ id: Int) -> some View {
        LabeledContent {
            Text("\(id)")
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
        } label: {
            Text("Symbolic Hotkey ID")
                .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("detail.symbolicHotkeyID")
    }

    private func syncFromEntry() {
        combo = entry.combo
        isEnabled = entry.isEnabled
    }
}

#if DEBUG
#Preview("System Shortcut Detail") {
    SystemShortcutDetailView(entry: PreviewFixtures.sampleSystemEntry)
        .environment(PreviewFixtures.makeStore())
        .frame(width: 420, height: 420)
}
#endif
