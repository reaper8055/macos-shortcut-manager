import AppKit
import SwiftUI

/// Styled monospaced multiline editor used for shell scripts and AppleScript actions.
struct MonospacedScriptEditor: View {
    @Binding var text: String
    var minHeight: CGFloat = 150
    var expandsVertically: Bool = false
    var accessibilityLabel: String = "Script editor"
    var onFocusChange: (@MainActor (Bool) -> Void)? = nil

    @FocusState private var isFocused: Bool
    @State private var isAppKitFocused = false

    private var effectiveFocused: Bool {
        isFocused || isAppKitFocused
    }

    var body: some View {
        TextEditor(text: $text)
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .frame(minHeight: minHeight, maxHeight: expandsVertically ? .infinity : nil)
            .padding(4)
            .background(.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            .focused($isFocused)
            .background(ScriptEditorFocusBridge { focused in
                isAppKitFocused = focused
            })
            .onChange(of: effectiveFocused) { _, focused in
                onFocusChange?(focused)
            }
            .onDisappear {
                isAppKitFocused = false
                onFocusChange?(false)
            }
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Enter multi-line script source")
    }
}

private struct ScriptEditorFocusBridge: NSViewRepresentable {
    var onFocusChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> FocusBridgeView {
        FocusBridgeView(onFocusChange: onFocusChange)
    }

    func updateNSView(_ nsView: FocusBridgeView, context: Context) {
        nsView.onFocusChange = onFocusChange
    }

    final class FocusBridgeView: NSView {
        var onFocusChange: @MainActor (Bool) -> Void
        private var observation: NSKeyValueObservation?
        private var lastReported = false

        init(onFocusChange: @escaping @MainActor (Bool) -> Void) {
            self.onFocusChange = onFocusChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                observation?.invalidate()
                observation = nil
                if lastReported {
                    lastReported = false
                    let callback = onFocusChange
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { callback(false) }
                    }
                }
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation?.invalidate()
            observation = nil
            guard let window else { return }
            observation = window.observe(\.firstResponder, options: [.new]) { [weak self] win, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let isScriptView: Bool
                    if let textView = win.firstResponder as? NSTextView {
                        isScriptView = textView.isEditable && !textView.isFieldEditor
                    } else {
                        isScriptView = false
                    }
                    guard isScriptView != self.lastReported else { return }
                    self.lastReported = isScriptView
                    self.onFocusChange(isScriptView)
                }
            }
        }
    }
}
