import SwiftUI

/// Presents a confirmation dialog for a destructive action driven by an optional item.
struct DestructiveItemConfirmationModifier<Item>: ViewModifier {
    let title: (Item) -> String
    @Binding var item: Item?
    let confirmTitle: (Item) -> String
    let message: (Item) -> String
    let onConfirm: (Item) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            item.map(title) ?? "",
            isPresented: Binding(
                get: { item != nil },
                set: { if !$0 { item = nil } }
            ),
            titleVisibility: .visible,
            presenting: item
        ) { current in
            Button(confirmTitle(current), role: .destructive) {
                item = nil
                onConfirm(current)
            }
            Button("Cancel", role: .cancel) {
                item = nil
            }
        } message: { current in
            Text(message(current))
        }
    }
}

/// Presents a confirmation dialog for a destructive action driven by a Boolean binding.
struct DestructiveConfirmationModifier: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    let confirmTitle: String
    let message: String
    let onConfirm: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            title,
            isPresented: $isPresented,
            titleVisibility: .visible
        ) {
            Button(confirmTitle, role: .destructive) {
                onConfirm()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(message)
        }
    }
}

extension View {
    /// Attaches a destructive confirmation dialog keyed to an optional `item`.
    func destructiveConfirmation<Item>(
        _ title: String,
        item: Binding<Item?>,
        confirmTitle: String = "Delete",
        message: @escaping (Item) -> String,
        onConfirm: @escaping (Item) -> Void
    ) -> some View {
        modifier(DestructiveItemConfirmationModifier(
            title: { _ in title },
            item: item,
            confirmTitle: { _ in confirmTitle },
            message: message,
            onConfirm: onConfirm
        ))
    }

    /// Attaches a destructive confirmation dialog keyed to an optional `item` with dynamic title and confirm button label.
    func destructiveConfirmation<Item>(
        item: Binding<Item?>,
        title: @escaping (Item) -> String,
        confirmTitle: @escaping (Item) -> String = { _ in "Delete" },
        message: @escaping (Item) -> String,
        onConfirm: @escaping (Item) -> Void
    ) -> some View {
        modifier(DestructiveItemConfirmationModifier(
            title: title,
            item: item,
            confirmTitle: confirmTitle,
            message: message,
            onConfirm: onConfirm
        ))
    }

    /// Attaches a destructive confirmation dialog keyed to a Boolean binding.
    func destructiveConfirmation(
        _ title: String,
        isPresented: Binding<Bool>,
        confirmTitle: String = "Delete",
        message: String,
        onConfirm: @escaping () -> Void
    ) -> some View {
        modifier(DestructiveConfirmationModifier(
            title: title,
            isPresented: isPresented,
            confirmTitle: confirmTitle,
            message: message,
            onConfirm: onConfirm
        ))
    }
}
