import SwiftUI

struct CheatSheetSettingsTab: View {
    @AppStorage(AppSettingsKey.cheatSheetEnabled) private var cheatSheetEnabled = true
    @AppStorage(AppSettingsKey.cheatSheetHoldDuration) private var cheatSheetHoldDuration = AppSettingsKey.defaultHoldDuration

    private var clampedDuration: Double {
        AppSettingsKey.clampedHoldDuration(from: cheatSheetHoldDuration)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Show shortcut cheat sheet when holding ⌘", isOn: $cheatSheetEnabled)
                Slider(value: $cheatSheetHoldDuration, in: AppSettingsKey.holdDurationRange, step: 0.2) {
                    Text("Hold duration: \(clampedDuration, specifier: "%.1f")s")
                }
                Text("Hold the Command (⌘) key by itself in any application to see an overlay of its menu shortcuts. Requires Accessibility permission for other apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Preview") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("See how the floating overlay looks")
                            .font(.callout)
                        Text("Displays Shortcut Manager's menu shortcuts in the centered HUD overlay.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        CheatSheetController.shared.showPreview()
                    } label: {
                        Label("Preview Cheat Sheet", systemImage: "eye")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            let clamped = AppSettingsKey.clampedHoldDuration(from: cheatSheetHoldDuration)
            if clamped != cheatSheetHoldDuration {
                cheatSheetHoldDuration = clamped
            }
        }
    }
}

#if DEBUG
#Preview("Cheat Sheet Settings") {
    CheatSheetSettingsTab()
        .frame(width: 500, height: 360)
}
#endif
