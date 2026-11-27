import AppKit
import SwiftUI

/// Inline AppKit `NSSearchField` wrapper with immediate search updates and `⌘F` focus support.
@MainActor
struct InlineSearchField: NSViewRepresentable {
    @Binding var text: String
    var focusNonce: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self, initialFocusNonce: focusNonce)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let searchField = NSSearchField()
        searchField.placeholderString = "Search name, key, or symbol… (⌘F)"
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.controlSize = .regular
        searchField.bezelStyle = .roundedBezel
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
        return searchField
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if !context.coordinator.isUpdatingFromField && nsView.stringValue != text {
            nsView.stringValue = text
        }
        if context.coordinator.lastFocusNonce != focusNonce {
            context.coordinator.lastFocusNonce = focusNonce
            DispatchQueue.main.async {
                guard let window = nsView.window else { return }
                window.makeFirstResponder(nsView)
                nsView.selectText(nil)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSearchField, context: Context) -> CGSize? {
        let fitting = nsView.fittingSize
        return CGSize(width: proposal.width ?? max(185, fitting.width), height: fitting.height)
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: InlineSearchField
        var lastFocusNonce: Int
        var isUpdatingFromField = false

        init(parent: InlineSearchField, initialFocusNonce: Int) {
            self.parent = parent
            self.lastFocusNonce = initialFocusNonce
        }

        @objc func searchAction(_ sender: NSSearchField) {
            syncText(from: sender)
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
