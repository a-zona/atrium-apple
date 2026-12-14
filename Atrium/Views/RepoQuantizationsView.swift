import SwiftUI

/// Quantization browser: the GGUF files of a HuggingFace repo tapped in the
/// model library's search results, sorted smallest-first, each row with a
/// device-fit badge and a download control (quantization plan, Task 5).
/// Pushed from `ModelLibraryView` via `.navigationDestination(item:)`.
struct RepoQuantizationsView: View {
    let viewModel: ModelLibraryViewModel
    let repo: HuggingFaceSearchResult

    var body: some View {
        List {
            if viewModel.isLoadingRepoFiles
                || (viewModel.repoFiles == nil && viewModel.repoFilesError == nil) {
                // First-frame guard: `repoFiles` stays nil until the first
                // successful fetch, so this also covers the frame before
                // `.task` fires — the loading hint never flashes an empty list.
                ProgressView("Loading files...")
            } else if let error = viewModel.repoFilesError {
                Text(error).foregroundStyle(.red)
                Button("Try again") {
                    Task { await viewModel.openRepoFiles(repoID: repo.id) }
                }
            } else if viewModel.ggufFiles.isEmpty {
                // Reached only when not loading and error-free: the repo
                // loaded fine but holds no GGUF files.
                VStack(alignment: .leading, spacing: 4) {
                    Text("No GGUF files in this repo.")
                    Text("Quantized repos usually end in -GGUF (e.g. bartowski/..., unsloth/...).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(viewModel.ggufFiles, id: \.path) { file in
                    repoFileRow(file)
                }
            }
        }
        .navigationTitle(repo.id)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.openRepoFiles(repoID: repo.id)
        }
        .onDisappear {
            // The view model owns the browsing state; clear it on the way out
            // so a later push of a *different* repo can't show the previous
            // repo's files on its first frame.
            viewModel.closeRepoFiles()
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func repoFileRow(_ file: HFRepoFile) -> some View {
        let id = viewModel.searchDownloadID(file: file, repoID: repo.id)
        let installed = viewModel.installed.contains { $0.id == id }
        let task = viewModel.tasks[id]
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(QuantizationLabel.parse(fromFilename: file.path)).font(.body)
                    Text("\(Self.sizeFormatter.string(fromByteCount: file.sizeBytes)) · \(file.path)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    DeviceFitBadge(fit: viewModel.fit(forFile: file))
                }
                Spacer()
                searchDownloadControl(file: file, id: id, installed: installed, task: task)
            }
            if let task, case .downloading(let fraction) = task.state {
                ProgressView(value: fraction)
            }
            if let task, case .failed(let message) = task.state {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }

    /// Same visual grammar as the library's `downloadControl`: installed →
    /// checkmark, in-flight → Cancel, otherwise → Download.
    @ViewBuilder
    private func searchDownloadControl(file: HFRepoFile, id: String,
                                       installed: Bool, task: DownloadTask?) -> some View {
        if installed {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
        } else if let task, !isTerminal(task.state) {
            Button("Cancel") { viewModel.cancelDownload(id: id) }
                .buttonStyle(.bordered)
        } else {
            Button("Download") { viewModel.startSearchDownload(file, repoID: repo.id) }
                .buttonStyle(.borderedProminent)
        }
    }

    private func isTerminal(_ state: DownloadState) -> Bool {
        if case .completed = state { return true }
        if case .failed = state { return true }
        if case .cancelled = state { return true }
        return false
    }

    /// Byte sizes in `.file` count style — same formatter shape as the
    /// library's STT rows.
    private static let sizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()
}
