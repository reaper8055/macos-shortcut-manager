import AppKit
import SwiftUI

/// Borderless AppKit `NSSearchField` embedded inside `OmniboxFilterBar` with vertically centered
/// placeholder/editor geometry, immediate search updates, and `⌘F` focus support.
@MainActor
struct InlineSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = "Search name, category, or key symbol… (⌘F)"
    var focusNonce: Int
    var resignFocus: Bool = false
    var minFieldWidth: CGFloat = 180
    var onFocusChange: (@MainActor (Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self, initialFocusNonce: focusNonce)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let searchField = OmniboxNSSearchField()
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
        if resignFocus,
           let window = nsView.window,
           let responder = window.firstResponder,
           (responder === nsView || nsView.currentEditor() != nil) {
            window.makeFirstResponder(nil)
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
        return CGSize(width: width, height: 24)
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

        private func syncText(from field: NSSearchField) {
            let value = field.stringValue
            guard parent.text != value else { return }
            isUpdatingFromField = true
            parent.text = value
            isUpdatingFromField = false
        }
    }
}

private final class OmniboxNSSearchField: NSSearchField {
    override class var cellClass: AnyClass? {
        get { OmniboxSearchFieldCell.self }
        set {}
    }
}

private final class OmniboxSearchFieldCell: NSSearchFieldCell {
    private func verticallyCentered(_ rect: NSRect) -> NSRect {
        let activeFont = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let lineHeight = ceil(activeFont.ascender - activeFont.descender + activeFont.leading)
        guard rect.height > lineHeight else { return rect }
        let y = rect.minY + floor((rect.height - lineHeight) / 2.0)
        return NSRect(x: rect.minX, y: y, width: rect.width, height: lineHeight)
    }

    override func searchButtonRect(forBounds rect: NSRect) -> NSRect {
        .zero
    }

    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        verticallyCentered(super.searchTextRect(forBounds: rect))
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        verticallyCentered(super.drawingRect(forBounds: rect))
    }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        verticallyCentered(super.titleRect(forBounds: rect))
    }

    override func edit(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        event: NSEvent?
    ) {
        super.edit(
            withFrame: verticallyCentered(rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            event: event
        )
    }

    override func select(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        start selStart: Int,
        length selLength: Int
    ) {
        super.select(
            withFrame: verticallyCentered(rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }

    override func cancelButtonRect(forBounds rect: NSRect) -> NSRect {
        var base = super.cancelButtonRect(forBounds: rect)
        guard base.height > 0, rect.height > base.height else { return base }
        base.origin.y = rect.minY + floor((rect.height - base.height) / 2.0)
        return base
    }
}
