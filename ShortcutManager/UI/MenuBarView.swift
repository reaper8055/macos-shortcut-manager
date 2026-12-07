import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?

    @AppStorage(AppSettingsKey.iconVariant) private var iconVariantRaw = AppIconVariant.optionA.rawValue
    @State private var query = ""
    @State private var highlightedIndex = 0
    var onDismiss: (@MainActor () -> Void)? = nil

    init(onDismiss: (@MainActor () -> Void)? = nil, initialQuery: String = "") {
        self.onDismiss = onDismiss
        _query = State(initialValue: initialQuery)
    }

    private var activeVariant: AppIconVariant {
        AppIconVariant(rawValue: iconVariantRaw) ?? .optionA
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    private static let searchResultLimit = 8

    private var allMatchingEntries: [ShortcutEntry] {
        guard !trimmedQuery.isEmpty else { return [] }
        return store.filteredEntries(
            scope: .all,
            criteria: ShortcutFilterCriteria(query: trimmedQuery, enabledFilter: .enabled)
        )
    }

    private var matchingEntries: [ShortcutEntry] {
        Array(allMatchingEntries.prefix(Self.searchResultLimit))
    }

    private var enabledCustomHotkeys: [CustomHotkey] {
        store.customHotkeys.filter(\.isEnabled)
    }

    private var disabledCustomHotkeys: [CustomHotkey] {
        store.customHotkeys.filter { !$0.isEnabled }
    }

    private var orderedCustomHotkeys: [CustomHotkey] {
        enabledCustomHotkeys + disabledCustomHotkeys
    }

    private var hasScrollableMiddle: Bool {
        !trimmedQuery.isEmpty || !store.customHotkeys.isEmpty
    }

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(activeVariant.appIconImageName)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text("Shortcut Manager")
                    .font(.headline)
                Spacer()
                if !store.conflictGroups.isEmpty {
                    Button {
                        ui.requestNavigate(sidebar: .conflicts, selecting: nil, clearFilters: true)
                        openMainWindow(selecting: nil)
                    } label: {
                        Label("\(store.conflictGroups.count)", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(store.conflictGroups.count) shortcut conflict(s)")
                    .accessibilityLabel("\(store.conflictGroups.count) shortcut \(store.conflictGroups.count == 1 ? "conflict" : "conflicts")")
                }
            }

            MenuBarSearchTextField(
                text: $query,
                focusNonce: ui.menuBarFocusNonce,
                onMoveUp: { _ = moveHighlight(by: -1) },
                onMoveDown: { _ = moveHighlight(by: 1) },
                onSubmit: { openHighlightedMatch() }
            )
            .onChange(of: query) { _, _ in highlightedIndex = 0 }

            if hasScrollableMiddle {
                ViewThatFits(in: .vertical) {
                    middleSections
                    ScrollView {
                        middleSections
                    }
                }
                .frame(maxHeight: 340)

                Divider()
            }

            if let error = store.backgroundError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text(error.message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Error: \(error.message)")
                    Spacer()
                    Button {
                        store.backgroundError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss error")
                }
                Divider()
            }
            if let feedback = store.lastActionFeedback {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: feedback.isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(feedback.isError ? .red : .secondary)
                        .accessibilityHidden(true)
                    Text(feedback.message)
                        .font(.caption)
                        .foregroundStyle(feedback.isError ? .red : .secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(feedback.isError ? "Error: \(feedback.message)" : feedback.message)
                    Spacer()
                    Button {
                        store.lastActionFeedback = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss status message")
                }
                Divider()
            }

            Toggle("Pause Custom Hotkeys", isOn: $store.customHotkeysPaused)
                .toggleStyle(.switch)
                .controlSize(.small)

            Divider()

            HStack {
                Button("Open Shortcut Manager") {
                    openMainWindow(selecting: nil)
                }
                .fixedSize()
                Spacer()
                Button("Settings…") {
                    onDismiss?()
                    if let coordinator {
                        coordinator.showSettingsWindow()
                    } else {
                        AppDelegate.showSettingsWindow()
                    }
                }
                .fixedSize()
                Button("Quit") {
                    onDismiss?()
                    NSApplication.shared.terminate(nil)
                }
                .fixedSize()
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    // MARK: Search keyboard navigation

    private func moveHighlight(by delta: Int) -> KeyPress.Result {
        let count = matchingEntries.count
        guard count > 0 else { return .ignored }
        highlightedIndex = min(max(highlightedIndex + delta, 0), count - 1)
        return .handled
    }

    private func openHighlightedMatch() {
        let matches = matchingEntries
        guard !matches.isEmpty else { return }
        let entry = matches[min(max(highlightedIndex, 0), matches.count - 1)]
        query = ""
        openMainWindow(selecting: entry.id)
    }

    private func showAllMatchesInMainWindow() {
        let text = trimmedQuery
        query = ""
        ui.requestNavigate(sidebar: .all, selecting: nil, clearFilters: true)
        if ui.pendingNavigation == nil {
            ui.searchText = text
        }
        openMainWindow(selecting: nil)
    }

    @ViewBuilder
    private var middleSections: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !trimmedQuery.isEmpty {
                if matchingEntries.isEmpty {
                    Text("No matching shortcuts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    let totalMatches = allMatchingEntries.count
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(matchingEntries.enumerated()), id: \.element.id) { index, entry in
                            let isHighlighted = index == highlightedIndex
                            Button {
                                query = ""
                                openMainWindow(selecting: entry.id)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(entry.title)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer(minLength: 4)
                                    if let combo = entry.combo {
                                        Text(combo.displayString)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .fixedSize()
                                    }
                                    Label("Open", systemImage: "arrow.up.forward.app")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .background(
                                    DesignTokens.Surface.row(isSelected: isHighlighted),
                                    in: RoundedRectangle(token: DesignTokens.Radius.chip)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Open in Shortcut Manager")
                            .accessibilityHint("Opens in Shortcut Manager")
                            .accessibilityAddTraits(isHighlighted ? .isSelected : [])
                        }

                        if totalMatches > Self.searchResultLimit {
                            Button {
                                showAllMatchesInMainWindow()
                            } label: {
                                Text("Show all \(totalMatches) in Shortcut Manager…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("menubar.showAll")
                            .accessibilityHint("Opens Shortcut Manager filtered to all \(totalMatches) matching shortcuts")
                        }
                    }
                }
                if !store.customHotkeys.isEmpty {
                    Divider()
                }
            }

            if !store.customHotkeys.isEmpty {
                Text("Custom Hotkeys")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                ForEach(orderedCustomHotkeys.prefix(6)) { hotkey in
                    let regError = store.hotkeyErrors[hotkey.id]
                    Button {
                        Task { await store.run(hotkey.action, hotkeyID: hotkey.id) }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Label(hotkey.name, systemImage: hotkey.action.kind.systemImage)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let regError {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .help(regError)
                                    .accessibilityLabel("Hotkey registration error: \(regError)")
                            }
                            if let combo = hotkey.combo {
                                Text(combo.displayString)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            Label("Run", systemImage: "play.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Run now")
                    .disabled(!hotkey.isEnabled)
                    .accessibilityHint(regError.map { "Registration error: \($0). Runs custom hotkey action." } ?? "Runs custom hotkey action")
                }

                if store.customHotkeys.count > 6 {
                    Button {
                        ui.requestNavigate(sidebar: .custom, selecting: nil, clearFilters: true)
                        openMainWindow(selecting: nil)
                    } label: {
                        Text("+\(store.customHotkeys.count - 6) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show all \(store.customHotkeys.count) custom hotkeys in main window")
                }

                if !disabledCustomHotkeys.isEmpty {
                    let disabledCount = disabledCustomHotkeys.count
                    let reviewTitle = disabledCount == 1
                        ? "1 disabled hotkey — Review…"
                        : "\(disabledCount) disabled hotkeys — Review…"
                    let targetID = disabledCustomHotkeys.first {
                        store.unreviewedImportedHotkeyIDs.contains($0.id)
                    }?.id ?? disabledCustomHotkeys.first?.id
                    Button {
                        ui.requestNavigate(
                            sidebar: .custom,
                            selecting: targetID.map { ShortcutEntry.id(forCustom: $0) },
                            clearFilters: true
                        )
                        openMainWindow(selecting: nil)
                    } label: {
                        Label(reviewTitle, systemImage: "exclamationmark.shield")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(reviewTitle)
                }
            }
        }
    }

    private func openMainWindow(selecting id: String?) {
        onDismiss?()
        if let id {
            ui.requestNavigate(sidebar: .all, selecting: id, clearFilters: true)
        }
        if let coordinator {
            coordinator.showMainWindow()
        } else {
            AppDelegate.showMainWindow()
        }
    }
}

/// AppKit rounded-bezel search text field for `MenuBarView` that auto-focuses when attached to a
/// window (or when `focusNonce` bumps on popover re-open) and routes ↑ / ↓ / Return from its field
/// editor to the search-results keyboard navigator.
@MainActor
private struct MenuBarSearchTextField: NSViewRepresentable {
    @Binding var text: String
    var focusNonce: Int
    var onMoveUp: @MainActor () -> Void
    var onMoveDown: @MainActor () -> Void
    var onSubmit: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self, initialFocusNonce: focusNonce)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = AutoFocusingMenuBarTextField()
        field.bezelStyle = .roundedBezel
        field.isBezeled = true
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.placeholderString = "Quick search shortcuts…"
        field.stringValue = text
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.setAccessibilityIdentifier("menubar.search")
        field.setAccessibilityLabel("Quick search shortcuts")
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if !coordinator.isUpdatingFromField && nsView.stringValue != text {
            nsView.stringValue = text
        }
        if coordinator.lastFocusNonce != focusNonce {
            coordinator.lastFocusNonce = focusNonce
            DispatchQueue.main.async {
                AutoFocusingMenuBarTextField.requestFocus(on: nsView)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MenuBarSearchTextField
        var lastFocusNonce: Int
        var isUpdatingFromField = false

        init(parent: MenuBarSearchTextField, initialFocusNonce: Int) {
            self.parent = parent
            self.lastFocusNonce = initialFocusNonce
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return
            }
            let value = field.stringValue
            guard parent.text != value else { return }
            isUpdatingFromField = true
            parent.text = value
            isUpdatingFromField = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            default:
                return false
            }
        }
    }
}

private final class AutoFocusingMenuBarTextField: NSTextField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                Self.requestFocus(on: self)
            }
        }
    }

    @MainActor
    static func requestFocus(on field: NSTextField) {
        guard let window = field.window else { return }
        if field.currentEditor() == nil {
            window.makeFirstResponder(field)
        }
        if let editor = field.currentEditor() {
            editor.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
        }
    }
}

#if DEBUG
#Preview("Menu Bar") {
    MenuBarView()
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
}
#endif
