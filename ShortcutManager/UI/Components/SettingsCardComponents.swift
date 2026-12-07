import AppKit
import SwiftUI

// Why these hand-rolled grouped cards (and `NativeSwitch`) instead of `Form.formStyle(.grouped)`:
//
// 1. 20pt cohesion across all 5 Settings tabs. `SettingsScrollContainer` / `GroupedSectionCard` give
//    every tab (General, Cheat Sheet, Backups, Permissions, Profiles) the same full-width 20pt outer
//    margin and 10pt card radius; `.grouped` forms inset differently and would not match
//    `BackupsSettingsTab`'s live `List`.
// 2. `fillsHeight` script-editor stretch. `GroupedSectionCard(fillsHeight:)` /
//    `GroupedCardRow(fillsHeight:)` let the script editor in `CustomHotkeyFormFields` grow with the
//    resizable sheet; `Form(.grouped)` rows are intrinsic-height and cannot absorb the extra space.
// 3. Real `NSSwitch` / `AXSwitch`. `NativeSwitch` wraps AppKit's `NSSwitch` so the controls keep the
//    macOS look and surface as `XCUIElementTypeSwitch` to UI tests; SwiftUI's `Toggle` in a grouped
//    form does not reliably expose that role.

/// Native AppKit `NSSwitch` wrapper so grouped card toggles preserve macOS switch look and `AXSwitch` semantics.
@MainActor
struct NativeSwitch: NSViewRepresentable {
    @Binding var isOn: Bool
    var isDisabled: Bool = false
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSSwitch {
        let control = NSSwitch()
        control.state = isOn ? .on : .off
        control.isEnabled = !isDisabled
        control.target = context.coordinator
        control.action = #selector(Coordinator.valueChanged(_:))
        control.setAccessibilityLabel(accessibilityLabel)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .vertical)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .vertical)
        return control
    }

    func updateNSView(_ nsView: NSSwitch, context: Context) {
        context.coordinator.parent = self
        let desiredState: NSControl.StateValue = isOn ? .on : .off
        if nsView.state != desiredState {
            nsView.state = desiredState
        }
        nsView.isEnabled = !isDisabled
        if nsView.accessibilityLabel() != accessibilityLabel {
            nsView.setAccessibilityLabel(accessibilityLabel)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSwitch, context: Context) -> CGSize? {
        nsView.fittingSize
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: NativeSwitch

        init(parent: NativeSwitch) {
            self.parent = parent
        }

        @objc func valueChanged(_ sender: NSSwitch) {
            let nextValue = sender.state == .on
            if parent.isOn != nextValue {
                parent.isOn = nextValue
                let syncedState: NSControl.StateValue = parent.isOn ? .on : .off
                if sender.state != syncedState {
                    sender.state = syncedState
                }
            }
        }
    }
}

/// Full-width scrollable settings container with consistent `20pt` outer margins across tabs.
struct SettingsScrollContainer<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                content()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Full-width macOS grouped card section matching the `20pt`-inset layout across Settings and forms.
struct GroupedSectionCard<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    var fillsHeight: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(
                maxWidth: .infinity,
                maxHeight: fillsHeight ? .infinity : nil,
                alignment: .topLeading
            )
            .background(
                RoundedRectangle(token: DesignTokens.Radius.card)
                    .fill(DesignTokens.Surface.card)
            )
            .overlay(
                RoundedRectangle(token: DesignTokens.Radius.card)
                    .strokeBorder(DesignTokens.Border.card, lineWidth: 1)
            )

            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -2)
            }
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: fillsHeight ? .infinity : nil,
            alignment: .topLeading
        )
    }
}

/// Standard padded row inside a `GroupedSectionCard` with an optional bottom divider.
struct GroupedCardRow<Content: View>: View {
    var showDivider: Bool = false
    var fillsHeight: Bool = false
    var verticalPadding: CGFloat = 10
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
                .padding(.horizontal, 14)
                .padding(.vertical, verticalPadding)
                .frame(
                    maxWidth: .infinity,
                    maxHeight: fillsHeight ? .infinity : nil,
                    alignment: .topLeading
                )

            if showDivider {
                Divider()
                    .opacity(DesignTokens.Opacity.softDivider)
                    .padding(.horizontal, 14)
            }
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: fillsHeight ? .infinity : nil,
            alignment: .topLeading
        )
    }
}

/// Switch toggle row inside a `GroupedSectionCard` preserving `.switch` accessibility traits.
struct GroupedToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var isDisabled: Bool = false
    var showDivider: Bool = false

    var body: some View {
        GroupedCardRow(showDivider: showDivider) {
            HStack(alignment: .center, spacing: 12) {
                Text(title)
                    .foregroundStyle(isDisabled ? .tertiary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                NativeSwitch(isOn: $isOn, isDisabled: isDisabled, accessibilityLabel: title)
            }
        }
    }
}
