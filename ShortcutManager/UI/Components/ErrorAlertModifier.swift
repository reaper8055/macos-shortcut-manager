import SwiftUI

/// Presents a scoped macOS alert for a view-local `PresentableError?`, displaying title, message, and recovery suggestion.
struct ErrorAlertModifier: ViewModifier {
    @Binding var error: PresentableError?

    func body(content: Content) -> some View {
        let isPresented = Binding<Bool>(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )
        content.alert(
            error?.title ?? "Shortcut Manager",
            isPresented: isPresented,
            presenting: error
        ) { _ in
            Button("OK", role: .cancel) { error = nil }
        } message: { item in
            if let recovery = item.recovery, !recovery.isEmpty {
                Text("\(item.message)\n\n\(recovery)")
            } else {
                Text(item.message)
            }
        }
    }
}

extension View {
    /// Attaches a view-scoped alert presenting `error` when non-nil.
    func errorAlert(_ error: Binding<PresentableError?>) -> some View {
        modifier(ErrorAlertModifier(error: error))
    }
}
