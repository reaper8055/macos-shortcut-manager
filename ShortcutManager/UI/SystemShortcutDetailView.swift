import SwiftUI

struct SystemShortcutDetailView: View {
    @Environment(ShortcutStore.self) private var store
    let entry: ShortcutEntry

    @State private var combo: KeyCombo?
    @State private var isEnabled: Bool = false

    private var systemID: Int? {
        if case .system(let id) = entry.source { return id }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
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

                Divider()

                if entry.isReadOnly {
                    Label("This shortcut uses a system-specific format that cannot be edited here.",
                          systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                } else if let id = systemID {
                    Form {
                        Toggle("Enabled", isOn: Binding(
                            get: { isEnabled },
                            set: { newValue in
                                guard newValue != isEnabled else { return }
                                isEnabled = newValue
                                if !store.setSystemEnabled(id: id, enabled: newValue) {
                                    syncFromEntry()
                                }
                            }
                        ))

                        LabeledContent("Key Combination") {
                            ShortcutRecorderView(
                                combo: $combo,
                                conflictScope: nil,
                                excludingEntryID: entry.id,
                                requireModifier: false
                            ) { newCombo in
                                if !store.setSystemShortcut(id: id, combo: newCombo, enabled: isEnabled) {
                                    syncFromEntry()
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
                            HStack {
                                Button("Reset to macOS Default") {
                                    if !store.resetSystemShortcut(id: id) {
                                        syncFromEntry()
                                    }
                                }
                                Text("Currently customized in com.apple.symbolichotkeys")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .formStyle(.grouped)
                }
            }
            .padding(20)
        }
        .onAppear { syncFromEntry() }
        .onChange(of: entry) { _, _ in syncFromEntry() }
    }

    private func syncFromEntry() {
        combo = entry.combo
        isEnabled = entry.isEnabled
    }
}
