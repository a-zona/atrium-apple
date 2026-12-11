import SwiftUI

/// Static statement of the app's privacy posture (spec §7.1).
struct PrivacyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Everything stays on this device", systemImage: "lock.shield")
                        .font(.title3.bold())
                    Text("Your chats, models, and voice audio are stored only on this device. Atrium has no accounts, no analytics, and no tracking.")
                    Text("The only network traffic is when you browse or download models from HuggingFace. Conversations and dictation never leave your device.")
                    Text("You can export any chat as Markdown or JSON at any time — your data is yours.")
                }
                .padding()
            }
            .navigationTitle("Privacy")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
