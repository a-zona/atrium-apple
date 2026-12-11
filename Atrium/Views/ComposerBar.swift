import SwiftUI

/// Text composer with send/stop. The mic button is a disabled placeholder until
/// Plan 3 ships dictation (spec §6).
struct ComposerBar: View {
    @Binding var draft: String
    let isGenerating: Bool
    let onSend: () -> Void
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("Message…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.systemGray6), in: Capsule())

            if isGenerating {
                Button(action: onStop) {
                    Image(systemName: "stop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop generating")
            } else {
                Button(action: onSend) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                         ? Color(.systemGray3) : Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send message")
            }

            Button {} label: {
                Image(systemName: "mic.fill")
                    .font(.title3)
                    .foregroundStyle(Color(.systemGray3))
            }
            .buttonStyle(.plain)
            .disabled(true)
            .accessibilityLabel("Voice dictation — coming soon")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
