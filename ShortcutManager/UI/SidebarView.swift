import SwiftUI

enum SidebarItem: Hashable {
    case all
    case conflicts
    case systemAll
    case systemCategory(String)
    case appMenusAll
    case appMenuDomain(String)
    case custom

    static func icon(forSystemCategory category: String) -> String {
        switch category {
        case "Mission Control": "macwindow.on.rectangle"
        case "Screenshots": "camera.viewfinder"
        case "Spotlight": "magnifyingglass"
        case "Keyboard": "keyboard"
        case "Input Sources": "globe"
        case "Accessibility": "accessibility"
        case "Launchpad & Dock": "dock.rectangle"
        case "App Shortcuts": "menubar.arrow.up.rectangle"
        default: "gearshape"
        }
    }
}

struct SidebarView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui

    private var sidebarSelection: Binding<SidebarItem?> {
        Binding(
            get: { ui.sidebar },
            set: { ui.requestSelectSidebar($0) }
        )
    }

    var body: some View {
        List(selection: sidebarSelection) {
            Section("Overview") {
                NavigationLink(value: SidebarItem.all) {
                    Label("All Shortcuts", systemImage: "command")
                        .badge(store.allEntries.count)
                }
                .accessibilityIdentifier("sidebar.all")
                NavigationLink(value: SidebarItem.conflicts) {
                    Label {
                        Text("Conflicts")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(
                                store.conflictGroups.isEmpty || ui.sidebar == .conflicts
                                    ? AnyShapeStyle(.primary)
                                    : AnyShapeStyle(.orange)
                            )
                    }
                    .badge(store.conflictGroups.count)
                }
                .accessibilityIdentifier("sidebar.conflicts")
                NavigationLink(value: SidebarItem.custom) {
                    Label("Custom Hotkeys", systemImage: "bolt.fill")
                        .badge(store.customHotkeys.count)
                }
                .accessibilityIdentifier("sidebar.custom")
            }

            Section("System Shortcuts") {
                NavigationLink(value: SidebarItem.systemAll) {
                    Label("All System", systemImage: "apple.logo")
                        .badge(store.systemEntries.count)
                }
                .accessibilityIdentifier("sidebar.systemAll")
                ForEach(store.systemCategories, id: \.self) { category in
                    NavigationLink(value: SidebarItem.systemCategory(category)) {
                        Label(category, systemImage: SidebarItem.icon(forSystemCategory: category))
                    }
                    .accessibilityIdentifier("sidebar.system.\(category)")
                }
            }

            Section("App Menu Shortcuts") {
                NavigationLink(value: SidebarItem.appMenusAll) {
                    Label("All Apps", systemImage: "menubar.rectangle")
                        .badge(store.appMenuEntries.count)
                }
                .accessibilityIdentifier("sidebar.appMenusAll")
                ForEach(store.appMenuDomains, id: \.domain) { item in
                    NavigationLink(value: SidebarItem.appMenuDomain(item.domain)) {
                        Label(item.name, systemImage: item.domain == PreferenceDomains.global ? "globe" : "app")
                    }
                    .accessibilityIdentifier("sidebar.appMenu.\(item.domain)")
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: store.appMenuDomains.map(\.domain)) { _, domains in
            if case .appMenuDomain(let selectedDomain) = ui.sidebar,
               !domains.contains(selectedDomain) {
                ui.sidebar = .appMenusAll
            }
        }
    }
}

#if DEBUG
#Preview("Sidebar") {
    SidebarView()
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
        .frame(width: 240, height: 500)
}
#endif
