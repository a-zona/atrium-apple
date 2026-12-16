import Foundation
import os

struct DeviceProfile: Sendable {
    /// Total physical RAM — the stable basis for fit grading / recommendations
    /// (#20). Per-process available memory (`os_proc_available_memory`) fluctuates
    /// with other apps' usage and under-reports what fits on an idle device.
    let totalRAMBytes: Int64
    let chipName: String
    let isSimulator: Bool
}

/// Probes the running device. Kept separate from FitGrader so grading is a
/// pure function testable with fixtures.
enum DeviceProfileProvider {
    static func current() -> DeviceProfile {
        DeviceProfile(
            totalRAMBytes: Int64(ProcessInfo.processInfo.physicalMemory),
            chipName: chipIdentifier(),
            isSimulator: isSimulator
        )
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    private static func chipIdentifier() -> String {
        var size: Int = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else {
            return "unknown"
        }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &bytes, &size, nil, 0) == 0 else {
            return "unknown"
        }
        let end = bytes.firstIndex(of: 0) ?? bytes.endIndex
        let utf8Bytes = bytes[..<end].map(UInt8.init(bitPattern:))
        return String(decoding: utf8Bytes, as: UTF8.self)
    }
}
