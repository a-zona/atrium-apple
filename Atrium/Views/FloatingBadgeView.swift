import SwiftUI

struct FloatingBadgeView: View {
    @State private var deviceInfo: DeviceInfo?
    private let deviceInfoService = DeviceInfoService()

    var body: some View {
        VStack {
            HStack {
                Spacer()

                if let info = deviceInfo {
                    Button {
                        // TODO: Scroll to Device Info section
                    } label: {
                        Text("RAM \(formatGB(info.ramUsed))/\(formatGB(info.ramTotal)) GB")
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)

            Spacer()
        }
        .task {
            // Update every 5 seconds
            while !Task.isCancelled {
                deviceInfo = deviceInfoService.getDeviceInfo()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func formatGB(_ bytes: Int64) -> String {
        String(format: "%.1f", Double(bytes) / 1_000_000_000)
    }
}