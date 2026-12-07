import SwiftUI

struct SettingsView: View {
    @Environment(\.openWindow) private var openWindow

    @State private var presentedSheet: ProfileSheet?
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
        .profileSheet(item: $presentedSheet)
        .onAppear {
            AppDelegate.registerOpenMainWindowAction { openWindow(id: SceneID.main) }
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
