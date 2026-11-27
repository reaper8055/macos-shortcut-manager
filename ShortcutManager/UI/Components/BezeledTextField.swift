import AppKit
import SwiftUI

/// AppKit-backed single-line rounded-bezel text field with genuine `placeholderTextColor`
/// rendering and no automatic Markdown or URL link styling in placeholder text.
@MainActor
struct BezeledTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let accessibilityLabel: String
    var requestInitialFocus: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> FocusableTextField {
        let field = FocusableTextField()
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.drawsBackground = true
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.allowsEditingTextAttributes = false
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.controlSize = .regular
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.stringValue = text
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultHigh, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(accessibilityLabel)
        field.onMoveToWindow = { [weak coordinator = context.coordinator, weak field] in
            guard let coordinator, let field else { return }
            coordinator.applyInitialFocusIfNeeded(on: field)
        }
        applyPlaceholder(to: field, coordinator: context.coordinator)
        return field
    }

    func updateNSView(_ nsView: FocusableTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        if !coordinator.isUpdatingFromField && nsView.stringValue != text {
            nsView.stringValue = text
        }
        if coordinator.lastPlaceholder != placeholder {
            applyPlaceholder(to: nsView, coordinator: coordinator)
        }
        if nsView.accessibilityLabel() != accessibilityLabel {
            nsView.setAccessibilityLabel(accessibilityLabel)
        }
        coordinator.applyInitialFocusIfNeeded(on: nsView)
    }

    static func dismantleNSView(_ nsView: FocusableTextField, coordinator: Coordinator) {
        nsView.onMoveToWindow = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FocusableTextField, context: Context) -> CGSize? {
        let fitting = nsView.fittingSize
        let width: CGFloat = if let proposedWidth = proposal.width, proposedWidth.isFinite {
            proposedWidth
        } else {
            max(200, fitting.width)
        }
        return CGSize(width: width, height: fitting.height)
    }

    private func applyPlaceholder(to field: NSTextField, coordinator: Coordinator) {
        coordinator.lastPlaceholder = placeholder
        field.placeholderString = nil
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor.placeholderTextColor,
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)
            ]
        )
    }

    @MainActor
    final class FocusableTextField: NSTextField {
        var onMoveToWindow: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onMoveToWindow?()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BezeledTextField
        var isUpdatingFromField = false
        var lastPlaceholder: String?
        var didApplyInitialFocus = false

        init(parent: BezeledTextField) {
            self.parent = parent
        }

        func applyInitialFocusIfNeeded(on field: NSTextField) {
            guard parent.requestInitialFocus, !didApplyInitialFocus, let window = field.window else {
                return
            }
            didApplyInitialFocus = true
            DispatchQueue.main.async {
                guard field.window === window,
                      window.firstResponder !== field.currentEditor() else { return }
                window.makeFirstResponder(field)
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if let textView = field.currentEditor() as? NSTextView, textView.hasMarkedText() {
                return
            }
            syncText(from: field)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            syncText(from: field)
        }

        private func syncText(from field: NSTextField) {
            let value = field.stringValue
            guard parent.text != value else { return }
            isUpdatingFromField = true
            parent.text = value
            isUpdatingFromField = false
        }
    }
}
