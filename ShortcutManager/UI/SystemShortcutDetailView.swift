import SwiftUI

struct SystemShortcutDetailView: View {
    @Environment(ShortcutStore.self) private var store
    let entry: ShortcutEntry
    var recorderSession: RecorderSession? = nil

    @State private var combo: KeyCombo?
    @State private var isEnabled: Bool
    @State private var presentedError: PresentableError?
    @State private var ownedRecorderSession = RecorderSession()

    private var activeRecorderSession: RecorderSession {
        recorderSession ?? ownedRecorderSession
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
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("System Shortcut", systemImage: "apple.logo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(entry.title)
                        .font(.title2.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    Text(entry.category)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let systemID {
                    Text("ID #\(systemID)")
                        .font(.caption.monospaced())
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: Capsule())
                }
            }
            .padding(20)

            Divider()

            if entry.isReadOnly {
                Label("This shortcut uses a system-specific format that cannot be edited here.",
                      systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(20)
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
                                    try store.setSystemEnabled(id: id, enabled: newValue)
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
                                        try store.setSystemShortcut(id: id, combo: newCombo, enabled: isEnabled)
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
                    }

                    if entry.isCustomized {
                        Section {
                            Button("Reset to macOS Default") {
                                do {
                                    try store.resetSystemShortcut(id: id)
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
