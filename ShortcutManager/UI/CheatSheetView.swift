import AppKit
import SwiftUI

/// HUD overlay view displaying an application's menu shortcuts grouped by top-level menu.
struct CheatSheetView: View {
    let appName: String
    let appIcon: NSImage?
    let items: [MenuItemInfo]
    var isPreview: Bool = false
    let onClose: () -> Void

    private var groupedMenus: [(menu: String, items: [MenuItemInfo])] {
        var order: [String] = []
        var dict: [String: [MenuItemInfo]] = [:]
        for item in items {
            let top = item.topMenu
            if dict[top] == nil { order.append(top) }
            dict[top, default: []].append(item)
        }
        return order.map { ($0, dict[$0] ?? []) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let appIcon {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                }
                Text("\(appName) Shortcuts")
                    .font(.title3.bold())
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, alignment: .leading)
                if isPreview {
                    Text("Preview")
                        .font(.caption2.weight(.semibold))
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(DesignTokens.Opacity.focusedFill), in: Capsule())
                }
                Spacer(minLength: 8)
                Text(isPreview ? "Press Esc or click × to close" : "Release ⌘ to close")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("Close cheat sheet")
            }
            .padding(.bottom, 4)

            Divider()

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), alignment: .topLeading)], spacing: 16) {
                    ForEach(groupedMenus, id: \.menu) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.menu)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { item in
                                let menuPath = item.path.dropFirst().joined(separator: " ▸ ")
                                HStack(alignment: .firstTextBaseline) {
                                    Text(menuPath)
                                        .font(.callout)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                        .help(menuPath)
                                    Spacer(minLength: 8)
                                    if let combo = item.combo {
                                        Text(combo.displayString)
                                            .font(.system(.callout, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .fixedSize()
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(token: DesignTokens.Radius.banner))
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThickMaterial, in: RoundedRectangle(token: DesignTokens.Radius.hud))
    }
}

#if DEBUG
#Preview("Cheat Sheet") {
    CheatSheetView(
        appName: "Safari",
        appIcon: nil,
        items: [
            MenuItemInfo(path: ["File", "New Tab"], combo: KeyCombo(keyCode: 17, modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["View", "Show Web Inspector"], combo: KeyCombo(keyCode: 34, modifiers: [.command, .option]), isEnabled: true)
        ],
        isPreview: true,
        onClose: {}
    )
    .frame(width: 600, height: 340)
}
#endif
