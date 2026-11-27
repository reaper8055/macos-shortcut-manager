import AppKit
import SwiftUI

/// Borderless AppKit `NSSearchField` embedded inside `OmniboxFilterBar` with immediate search updates,
/// `⌘F` focus support, and Backspace-when-empty token removal.
@MainActor
struct InlineSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = "Search name, category, or key symbol… (⌘F)"
    var focusNonce: Int
    var minFieldWidth: CGFloat = 100
    var onFocusChange: (@MainActor (Bool) -> Void)? = nil
    var onDeleteBackwardWhenEmpty: (@MainActor () -> Bool)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self, initialFocusNonce: focusNonce)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let searchField = NSSearchField()
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.controlSize = .regular
        searchField.font = .systemFont(ofSize: NSFont.systemFontSize)
        if let cell = searchField.cell as? NSSearchFieldCell {
            cell.searchButtonCell = nil
        }
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.stringValue = text
        searchField.delegate = context.coordinator
        searchField.target = context.coordinator
        searchField.action = #selector(Coordinator.searchAction(_:))
        searchField.setContentHuggingPriority(.defaultHigh, for: .vertical)
        searchField.setContentCompressionResistancePriority(.required, for: .vertical)
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.setAccessibilityLabel("Search shortcuts")
        searchField.setAccessibilityIdentifier("filter.search")
        searchField.toolTip = "Search by shortcut name, category, action, or key symbol (⌘F)"
        applyPlaceholder(to: searchField, coordinator: context.coordinator)
        return searchField
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if !coordinator.isUpdatingFromField && nsView.stringValue != text {
            nsView.stringValue = text
        }
        if coordinator.lastPlaceholder != placeholder {
            applyPlaceholder(to: nsView, coordinator: coordinator)
        }
        if coordinator.lastFocusNonce != focusNonce {
            coordinator.lastFocusNonce = focusNonce
            DispatchQueue.main.async {
                guard let window = nsView.window else { return }
                window.makeFirstResponder(nsView)
                nsView.selectText(nil)
                onFocusChange?(true)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSearchField, context: Context) -> CGSize? {
        let fitting = nsView.fittingSize
        let width: CGFloat = if let proposedWidth = proposal.width, proposedWidth.isFinite {
            max(minFieldWidth, proposedWidth)
        } else {
            max(185, fitting.width)
        }
        return CGSize(width: width, height: max(22, fitting.height))
    }

    private func applyPlaceholder(to searchField: NSSearchField, coordinator: Coordinator) {
        coordinator.lastPlaceholder = placeholder
        searchField.placeholderString = nil
        searchField.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor.placeholderTextColor,
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)
            ]
        )
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: InlineSearchField
        var lastFocusNonce: Int
        var lastPlaceholder: String?
        var isUpdatingFromField = false

        init(parent: InlineSearchField, initialFocusNonce: Int) {
            self.parent = parent
            self.lastFocusNonce = initialFocusNonce
        }

        @objc func searchAction(_ sender: NSSearchField) {
            syncText(from: sender)
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            let notify = parent.onFocusChange
            DispatchQueue.main.async {
                MainActor.assumeIsolated { notify?(true) }
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            if let textView = field.currentEditor() as? NSTextView, textView.hasMarkedText() {
                return
            }
            syncText(from: field)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            syncText(from: field)
            let notify = parent.onFocusChange
            DispatchQueue.main.async {
                MainActor.assumeIsolated { notify?(false) }
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.deleteBackward(_:)),
               control.stringValue.isEmpty,
               !textView.hasMarkedText() {
                return parent.onDeleteBackwardWhenEmpty?() ?? false
            }
            return false
        }

        private func syncText(from field: NSSearchField) {
            let value = field.stringValue
            guard parent.text != value else { return }
            isUpdatingFromField = true
            parent.text = value
            isUpdatingFromField = false
        }
    }
}
