import SwiftUI

/// About sheet (#45): the app's identity — name, app version + build,
/// llama.cpp runtime version, and the repo link. Values are read live from
/// `AppInfo` (bundle reads + `llama_version()`); nothing is hardcoded.
/// Presented from Manage Models' toolbar info button.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("Atrium")
                    .font(.title2.bold())
                Spacer()
                Text(AppInfo.versionLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("llama.cpp \(AppInfo.llamaVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("github.com/a-zona/atrium-apple", destination: AppInfo.githubURL)
                    .font(.caption)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
            .navigationTitle("About")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
