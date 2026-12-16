import SwiftUI

struct FloatingBadgeView: View {
    @State private var deviceInfo: DeviceInfo?
    @State private var cpuUsage: Double?
    private let deviceInfoService = DeviceInfoService()
    private let cpuMonitor = CPUUsageMonitor()

    var body: some View {
        VStack {
            HStack {
                Spacer()

                if let info = deviceInfo {
                    Button {
                        // TODO: Scroll to Device Info section
                    } label: {
                        Text(badgeText(for: info))
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .padding(.top, 52)

            Spacer()
        }
        .task {
            // Update every 5 seconds
            while !Task.isCancelled {
                deviceInfo = deviceInfoService.getDeviceInfo()
                cpuUsage = cpuMonitor.usage()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func badgeText(for info: DeviceInfo) -> String {
        var text = "RAM \(formatGB(info.systemRamUsed))/\(formatGB(info.ramTotal)) GB"
        if let cpuUsage {
            text += " · CPU \(Int((cpuUsage * 100).rounded()))%"
        }
        return text
    }

    private func formatGB(_ bytes: Int64) -> String {
        String(format: "%.1f", Double(bytes) / 1_000_000_000)
    }
}
