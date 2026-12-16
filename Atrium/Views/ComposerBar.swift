import SwiftUI

/// Text composer with send/stop and push-to-talk dictation (spec §6.2):
/// tap the mic to record, tap again to stop and transcribe; the transcript
/// lands in `draft` for review — never auto-sent. While recording, a
/// left-drift swipe (or the explicit xmark) discards the take.
struct ComposerBar: View {
    @Binding var draft: String
    let isGenerating: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let dictation: DictationViewModel

    var body: some View {
        VStack(spacing: 6) {
            if SlashCommand.showsCommandPopup(for: draft) {
                commandPopup
            }
            composerRow
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// The "/" autocomplete popup (#24): commands whose invocation the current
    /// draft prefixes, each with its one-line description. Tapping one fills the
    /// draft with its invocation (the user still presses send).
    private var commandPopup: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(SlashCommand.matchingCommands(for: draft), id: \.self) { command in
                Button {
                    draft = command.invocation
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(command.invocation)
                            .font(.subheadline).fontWeight(.semibold)
                        Text(command.summary)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(Color(.systemGray4), lineWidth: 0.5)
        )
    }

    private var composerRow: some View {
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
                        .font(.title)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Stop generating")
            } else {
                Button(action: onSend) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                         ? Color(.systemGray3) : Color.accentColor)
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send message")
            }

            // Dictation control (spec §6.2 push-to-talk)
            HStack(spacing: 8) {
                if dictation.state == .recording {
                    // Explicit cancel affordance (accessibility + discoverability
                    // fallback — the swipe alone is not reachable by VoiceOver).
                    Button(action: dictation.cancel) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color(.systemGray2))
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Discard recording")
                }

                Button {
                    Task { await dictation.toggle() }
                } label: {
                    switch dictation.state {
                    case .idle:
                        Image(systemName: "mic.fill")
                            .font(.title)
                            .foregroundStyle(Color(.systemGray2))
                    case .recording:
                        DictationLevelBars(levels: dictation.levels)
                            .foregroundStyle(.red)
                    case .transcribing:
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 24, height: 24)
                    }
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(dictation.state == .transcribing)
                .accessibilityLabel(dictation.state == .recording ? "Stop dictation" : "Start dictation")
                .simultaneousGesture(
                    // Slide-left cancel (spec §6.2): ≥40pt left drift discards
                    // the recording. simultaneousGesture keeps the button's tap
                    // (tap-to-stop) working for sub-threshold movement.
                    DragGesture(minimumDistance: 16)
                        .onEnded { value in
                            if value.translation.width <= -40 { dictation.cancel() }
                        }
                )
            }
        }
    }
}

/// Live waveform feedback for the composer's mic button: five capsules whose
/// heights follow the capturer's RMS ticks (spec §6.2). `levels` is optional —
/// nil whenever no session owns it — and this view is only constructed while
/// the dictation state is `.recording`, at which point the stream is live and
/// finishes when the session ends (the consume task then drains and exits).
struct DictationLevelBars: View {
    let levels: AsyncStream<CapturedLevel>?

    @State private var scale: CGFloat = 0.15

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { _ in
                Capsule()
                    .frame(width: 3, height: 20)
                    .scaleEffect(y: scale, anchor: .bottom)
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.12), value: scale)
        .accessibilityHidden(true)
        .task { await consume() }
    }

    private func consume() async {
        guard let levels else { return }
        for await level in levels {
            // RMS arrives normalized 0...1 and ALREADY carries the capturer's
            // ×4 UI gain (AVAudioCapturer.swift, "modest gain for UI
            // visibility") — no second boost here (review fix round 1,
            // Finding 3); just clamp to the 0.15...1.0 visual range.
            scale = min(1.0, max(0.15, CGFloat(level.rms)))
        }
    }
}
