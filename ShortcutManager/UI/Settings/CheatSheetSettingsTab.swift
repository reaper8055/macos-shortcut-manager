import SwiftUI

struct CheatSheetSettingsTab: View {
    @AppStorage(AppSettingsKey.cheatSheetEnabled) private var cheatSheetEnabled = true
    @AppStorage(AppSettingsKey.cheatSheetHoldDuration) private var cheatSheetHoldDuration = AppSettingsKey.defaultHoldDuration

    private var clampedDuration: Double {
        AppSettingsKey.clampedHoldDuration(from: cheatSheetHoldDuration)
    }

    var body: some View {
        SettingsScrollContainer {
            GroupedSectionCard(
                title: "Hold-⌘ Cheat Sheet",
                footer: "Hold the Command (⌘) key by itself in any application to see an overlay of its menu shortcuts. Requires Accessibility permission for other apps."
            ) {
                GroupedToggleRow(
                    title: "Show shortcut cheat sheet when holding ⌘",
                    isOn: $cheatSheetEnabled,
                    showDivider: true
                )

                GroupedCardRow {
                    HStack(spacing: 12) {
                        Text("Hold duration: \(clampedDuration, specifier: "%.1f")s")
                            .monospacedDigit()
                        Spacer(minLength: 12)
                        Slider(value: $cheatSheetHoldDuration, in: AppSettingsKey.holdDurationRange, step: 0.2)
                            .labelsHidden()
                            .frame(maxWidth: 260)
                            .accessibilityLabel("Hold duration")
                    }
                }
            }

            GroupedSectionCard(title: "Preview") {
                GroupedCardRow {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("See how the floating overlay looks")
                                .font(.callout)
                            Text("Displays Shortcut Manager's menu shortcuts in the centered HUD overlay.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button {
                            CheatSheetController.shared.showPreview()
                        } label: {
                            Label("Preview Cheat Sheet", systemImage: "eye")
                        }
                        .fixedSize()
                    }
                }
            }
        }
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
        .frame(width: 660, height: 480)
}
#endif
