import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// In-app feedback sheet (#26): compose a bug/feature report, attach screenshots
/// (copied to the clipboard on submit), and hand off to GitHub's pre-filled
/// new-issue page. The app holds NO GitHub credentials — the user reviews,
/// pastes their screenshots, and submits in the browser with their own login.
struct FeedbackView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var type: FeedbackType = .bug
    @State private var summary = ""
    @State private var description = ""
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showHelp = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Type") {
                    Picker("Feedback type", selection: $type) {
                        ForEach(FeedbackType.allCases) { feedbackType in
                            Text(feedbackType.displayName).tag(feedbackType)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Summary") {
                    TextField("Short title", text: $summary)
                }

                Section {
                    TextEditor(text: $description)
                        .frame(minHeight: 120)
                } header: {
                    HStack {
                        Text("Description")
                        Spacer()
                        Button { showHelp = true } label: {
                            Image(systemName: "questionmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Feedback help")
                    }
                } footer: {
                    Text("What happened, what you expected, and steps to reproduce help the most.")
                }

                Section {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 5, matching: .images) {
                        Label(pickerItems.isEmpty
                              ? "Add screenshots"
                              : "\(pickerItems.count) screenshot\(pickerItems.count == 1 ? "" : "s") selected",
                              systemImage: "photo.on.rectangle.angled")
                    }
                    if !pickerItems.isEmpty {
                        Text("On submit, screenshots are copied to your clipboard — paste them into the GitHub issue (it hosts the upload).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Screenshots (optional)")
                }
            }
            .navigationTitle("Send Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") {
                        Task { @MainActor in
                            await copyScreenshotsToPasteboard()
                            let url = FeedbackReporter.composeIssueURL(
                                type: type, summary: summary, description: description,
                                deviceInfo: Self.deviceInfoLine(),
                                screenshotCount: pickerItems.count)
                            dismiss()
                            if let url {
                                // Completion-handler form: in an async context the
                                // SDK's async `open` overload wins resolution, so the
                                // plain sync call needs `await` (and its result type
                                // varies); this form is unambiguous.
                                UIApplication.shared.open(url, options: [:]) { _ in }
                            }
                        }
                    }
                    .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $showHelp) { FeedbackHelpView() }
        }
    }

    /// Load the picked photos and place them on the pasteboard as JPEGs so the
    /// user can paste them straight into the GitHub issue body.
    @MainActor
    private func copyScreenshotsToPasteboard() async {
        guard !pickerItems.isEmpty else { return }
        var items: [[String: Any]] = []
        for item in pickerItems {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let jpeg = image.jpegData(compressionQuality: 0.92) else { continue }
            let entry: [String: Any] = [UTType.jpeg.identifier: jpeg]
            items.append(entry)
        }
        if !items.isEmpty {
            UIPasteboard.general.items = items
        }
    }

    /// Device/app context appended to the issue body (useful for bug reports).
    private static func deviceInfoLine() -> String {
        let info = DeviceInfoService().getDeviceInfo()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = os.patchVersion > 0
            ? "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
            : "\(os.majorVersion).\(os.minorVersion)"
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "📱 \(info.cpuType) · iOS \(osVersion) · Atrium \(appVersion)"
    }
}

/// Help for the feedback sheet (#26): how to write a useful report, how to take
/// a screenshot on the user's device, and where the feedback goes.
struct FeedbackHelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GroupBox("Writing a helpful report") {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Say what you were doing and what happened.", systemImage: "1.circle")
                            Label("Include what you expected instead.", systemImage: "2.circle")
                            Label("Add steps to reproduce if you can.", systemImage: "3.circle")
                            Label("Screenshots help — attach them, then paste into the issue.", systemImage: "4.circle")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    GroupBox("Taking a screenshot") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("• Face ID iPhone / iPad: press Side (or Top) + Volume Up together.")
                            Text("• iPad with a Home button: press Top + Home together.")
                            Text("Then paste the screenshot into the issue description on GitHub.")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    GroupBox("Where it goes") {
                        Text("Feedback opens a pre-filled GitHub issue on the Atrium repository. You review and submit it there with your own GitHub account — the app never sees your credentials, and nothing is sent until you submit.")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .navigationTitle("Feedback Help")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}