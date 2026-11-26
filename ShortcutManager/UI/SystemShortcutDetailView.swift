import SwiftUI

struct SystemShortcutDetailView: View {
    @Environment(ShortcutStore.self) private var store
    let entry: ShortcutEntry

    @State private var combo: KeyCombo?
    @State private var isEnabled: Bool
    @State private var presentedError: PresentableError?

    init(entry: ShortcutEntry) {
        self.entry = entry
        _combo = State(initialValue: entry.combo)
        _isEnabled = State(initialValue: entry.isEnabled)
    }

    private var systemID: Int? {
        if case .system(let id) = entry.source { return id }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("System Shortcut", systemImage: "apple.logo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(entry.title)
                        .font(.title2.bold())
                    Text(entry.category)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let systemID {
                    Text("ID #\(systemID)")
                        .font(.caption.monospaced())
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

                    LabeledContent("Key Combination") {
                        ShortcutRecorderView(
                            combo: $combo,
                            conflictScope: nil,
                            excludingEntryID: entry.id,
                            requireModifier: false,
                            showConflicts: isEnabled
                        ) { newCombo in
                            do {
                                try store.setSystemShortcut(id: id, combo: newCombo, enabled: isEnabled)
                            } catch {
                                syncFromEntry()
                                presentedError = PresentableError(error)
                            }
                        }
                    }

                    if let defaultCombo = entry.defaultCombo {
                        LabeledContent("macOS Default") {
                            Text(defaultCombo.displayString)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if entry.isCustomized {
                        VStack(alignment: .leading, spacing: 6) {
                            Button("Reset to macOS Default") {
                                do {
                                    try store.resetSystemShortcut(id: id)
                                } catch {
                                    syncFromEntry()
                                    presentedError = PresentableError(error)
                                }
                            }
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
