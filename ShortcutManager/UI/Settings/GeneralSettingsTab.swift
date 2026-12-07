import AppKit
import SwiftUI

struct GeneralSettingsTab: View {
    @Environment(ShortcutStore.self) private var store: ShortcutStore?
    @AppStorage(AppSettingsKey.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(AppSettingsKey.hideDockIconWhenClosed) private var hideDockIconWhenClosed = true
    @AppStorage(AppSettingsKey.customHotkeysPaused) private var storedCustomHotkeysPaused = false
    @AppStorage(AppSettingsKey.iconVariant) private var iconVariantRaw = AppIconVariant.optionA.rawValue

    @State private var launchAtLoginStatus = LaunchAtLogin.status
    @State private var launchAtLoginError: String?

    private var activeVariant: AppIconVariant {
        AppIconVariant(rawValue: iconVariantRaw) ?? .optionA
    }

    private var pauseCustomHotkeysBinding: Binding<Bool> {
        Binding(
            get: { store?.customHotkeysPaused ?? storedCustomHotkeysPaused },
            set: { newValue in
                if let store {
                    store.customHotkeysPaused = newValue
                } else {
                    storedCustomHotkeysPaused = newValue
                }
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLoginStatus == .enabled || launchAtLoginStatus == .requiresApproval },
            set: { newValue in
                do {
                    try LaunchAtLogin.set(newValue)
                    launchAtLoginError = nil
                    launchAtLoginStatus = LaunchAtLogin.status
                } catch {
                    launchAtLoginError = error.localizedDescription
                    launchAtLoginStatus = LaunchAtLogin.status
                }
            }
        )
    }

    var body: some View {
        SettingsScrollContainer {
            GroupedSectionCard(title: "Startup & Menu Bar") {
                GroupedCardRow(showDivider: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 12) {
                            Text("Launch at login")
                            Spacer(minLength: 12)
                            NativeSwitch(isOn: launchAtLoginBinding, accessibilityLabel: "Launch at login")
                        }

                        if launchAtLoginStatus == .requiresApproval {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Label(
                                    "Approval required in System Settings → General → Login Items.",
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button("Open Login Items…") {
                                    LaunchAtLogin.openLoginItemsSettings()
                                }
                                .controlSize(.small)
                                .fixedSize()
                            }
                        }

                        if let launchAtLoginError {
                            Label(launchAtLoginError, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                GroupedToggleRow(
                    title: "Show icon in menu bar",
                    isOn: $showMenuBarIcon,
                    showDivider: true
                )
                .onChange(of: showMenuBarIcon) { _, newValue in
                    if !newValue { hideDockIconWhenClosed = false }
                    AppDelegate.updateActivationPolicy()
                }

                GroupedToggleRow(
                    title: "Hide Dock icon when main window is closed",
                    isOn: $hideDockIconWhenClosed,
                    isDisabled: !showMenuBarIcon,
                    showDivider: false
                )
                .onChange(of: hideDockIconWhenClosed) { _, _ in
                    AppDelegate.updateActivationPolicy()
                }
            }

            GroupedSectionCard(title: "Global Hotkeys") {
                GroupedCardRow {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pause custom global hotkeys")
                            Text("Temporarily suspend custom hotkeys from triggering without disabling individual shortcuts.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        NativeSwitch(
                            isOn: pauseCustomHotkeysBinding,
                            accessibilityLabel: "Pause custom global hotkeys"
                        )
                    }
                }
            }

            GroupedSectionCard(title: "Icon Appearance") {
                GroupedCardRow(verticalPadding: 12) {
                    HStack(spacing: 12) {
                        ForEach(AppIconVariant.allCases) { variant in
                            let isSelected = variant == activeVariant
                            Button {
                                iconVariantRaw = variant.rawValue
                                AppDelegate.applyApplicationIcon(variant: variant)
                            } label: {
                                VStack(spacing: 6) {
                                    HStack(spacing: 8) {
                                        Image(variant.appIconImageName)
                                            .resizable()
                                            .interpolation(.high)
                                            .frame(width: 44, height: 44)
                                            .accessibilityHidden(true)
                                        Image(variant.menuBarImageName)
                                            .resizable()
                                            .interpolation(.high)
                                            .frame(width: 18, height: 18)
                                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                            .accessibilityHidden(true)
                                    }
                                    Text(variant.title)
                                        .font(.caption.weight(isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? .primary : .secondary)
                                    Text(variant.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 8)
                                .background(
                                    RoundedRectangle(token: DesignTokens.Radius.card)
                                        .fill(isSelected ? Color.accentColor.opacity(DesignTokens.Opacity.activeFill) : DesignTokens.Surface.card)
                                )
                                .overlay(
                                    RoundedRectangle(token: DesignTokens.Radius.card)
                                        .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .onAppear {
            launchAtLoginStatus = LaunchAtLogin.status
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLoginStatus = LaunchAtLogin.status
        }
    }
}

#if DEBUG
#Preview("General Settings") {
    GeneralSettingsTab()
        .environment(PreviewFixtures.makeStore())
        .frame(width: 580, height: 500)
}
#endif
