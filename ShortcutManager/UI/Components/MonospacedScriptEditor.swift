import SwiftUI

/// Styled monospaced multiline editor used for shell scripts and AppleScript actions.
struct MonospacedScriptEditor: View {
    @Binding var text: String
    var minHeight: CGFloat = 90
    var accessibilityLabel: String = "Script editor"

    var body: some View {
        TextEditor(text: $text)
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .frame(minHeight: minHeight)
            .padding(4)
            .background(.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Enter multi-line script source")
    }
}
