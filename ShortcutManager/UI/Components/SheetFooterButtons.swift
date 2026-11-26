import SwiftUI

/// Standardized sheet footer with optional busy indicator, Cancel button, and optional prominent default action.
struct SheetFooterButtons: View {
    var primaryTitle: String? = nil
    var cancelTitle: String = "Cancel"
    var isPrimaryDisabled: Bool = false
    var isBusy: Bool = false
    var isSuppressingShortcuts: Bool = false
    var isSuppressingDefaultAction: Bool = false
    let onCancel: () -> Void
    var onPrimary: (() -> Void)? = nil

    var body: some View {
        HStack {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
            }
            Spacer()
            Button(cancelTitle, role: .cancel, action: onCancel)
                .keyboardShortcut(isSuppressingShortcuts ? nil : .cancelAction)
                .disabled(isBusy)
            if let primaryTitle, let onPrimary {
                Button(primaryTitle, action: onPrimary)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut((isSuppressingShortcuts || isSuppressingDefaultAction) ? nil : .defaultAction)
                    .disabled(isPrimaryDisabled || isBusy)
            }
        }
    }
}
