import SwiftUI

struct ProfilesSettingsTab: View {
    @Binding var presentedSheet: SettingsSheet?

    var body: some View {
        Form {
            Section("Portable JSON Profiles") {
                HStack {
                    Button("Export Profile…") {
                        presentedSheet = .exportProfile
                    }
                    Button("Import Profile…") {
                        if let url = ProfileFilePanels.chooseProfileURL() {
                            presentedSheet = .importProfile(url)
                        }
                    }
                }
                Text("Profiles let you share or version-control your system shortcuts, app menu shortcuts, and custom hotkeys as a single JSON file.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

#if DEBUG
#Preview("Profiles Settings") {
    ProfilesSettingsTab(presentedSheet: .constant(nil))
        .frame(width: 500, height: 360)
}
#endif
