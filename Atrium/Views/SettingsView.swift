import SwiftUI

/// Settings (#49): app-level settings presented from the drawer's lower-left
/// gear. The About App section comes first; future sections (model defaults,
/// appearance, …) append below it as new `Section`s. All values read live from
/// `AppInfo` — nothing hardcoded.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("About App") {
                    LabeledContent("Version") { Text(AppInfo.versionLine) }
                    LabeledContent("llama.cpp") { Text(AppInfo.llamaVersion) }
                    Link("github.com/a-zona/atrium-apple", destination: AppInfo.githubURL)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
