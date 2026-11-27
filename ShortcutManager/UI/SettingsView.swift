import SwiftUI

/// Sheets that can be presented from the Settings window.
enum SettingsSheet: Identifiable, Hashable {
    case importProfile(URL)
    case exportProfile

    var id: String {
        switch self {
        case .importProfile(let url): "import.\(url.path)"
        case .exportProfile: "export"
        }
    }
}

struct SettingsView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    @State private var presentedSheet: SettingsSheet?
    @State private var presentedError: PresentableError?

    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label("General", systemImage: "gearshape") }

            CheatSheetSettingsTab()
                .tabItem { Label("Cheat Sheet", systemImage: "rectangle.grid.2x2") }

            BackupsSettingsTab(presentedError: $presentedError)
                .tabItem { Label("Backups", systemImage: "clock.arrow.circlepath") }

            PermissionsSettingsTab()
                .tabItem { Label("Permissions", systemImage: "hand.raised") }

            ProfilesSettingsTab(presentedSheet: $presentedSheet)
                .tabItem { Label("Profiles", systemImage: "square.and.arrow.up.on.square") }
        }
        .frame(minWidth: 580, idealWidth: 580, maxWidth: 580, minHeight: 480, idealHeight: 520)
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .exportProfile:
                ExportProfileSheet()
                    .environment(store)
            case .importProfile(let url):
                ImportProfileSheet(fileURL: url)
                    .environment(store)
            }
        }
        .onAppear {
            AppDelegate.registerOpenMainWindowAction { openWindow(id: "main") }
        }
        .errorAlert($presentedError)
    }
}

#if DEBUG
#Preview("Settings") {
    SettingsView()
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
}
#endif
