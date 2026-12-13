import Foundation
import Darwin

/// A snapshot of device hardware info gathered by `DeviceInfoService`.
struct DeviceInfo: Sendable {
    let cpuType: String
    let coreCount: Int
    let ramTotal: Int64  // bytes
    let ramUsed: Int64   // bytes
    let diskFree: Int64  // bytes
    let diskTotal: Int64 // bytes
}

/// Gathers static-ish device info (CPU, cores, RAM, disk) for the device info
/// section and resource badge. All APIs work on both simulator and device;
/// failures degrade gracefully (defaults rather than traps).
struct DeviceInfoService: Sendable {
    func getDeviceInfo() -> DeviceInfo {
        let cpuType = getCpuType()
        let coreCount = ProcessInfo.processInfo.activeProcessorCount
        let ramTotal = Int64(ProcessInfo.processInfo.physicalMemory)
        let ramUsed = getRamUsed()
        let (diskFree, diskTotal) = getDiskSpace()

        return DeviceInfo(
            cpuType: cpuType,
            coreCount: coreCount,
            ramTotal: ramTotal,
            ramUsed: ramUsed,
            diskFree: diskFree,
            diskTotal: diskTotal
        )
    }

    // MARK: - Private helpers

    private func getCpuType() -> String {
        // `machdep.cpu.brand_string` is primarily a macOS sysctl and is commonly
        // unavailable on physical iOS devices, so fall back to `hw.machine`
        // (e.g. "iPhone17,1", "arm64") which is present on both. This keeps the
        // value informative rather than degrading to "Unknown" on device.
        if let brand = sysctlString("machdep.cpu.brand_string") {
            return brand
        }
        if let machine = sysctlString("hw.machine") {
            return machine
        }
        return "Unknown"
    }

    /// Reads a string-valued sysctl. Returns nil when the key is unavailable or
    /// empty, so callers can chain fallbacks.
    private func sysctlString(_ key: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }

        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return nil }

        let value = String(cString: bytes)
        return value.isEmpty ? nil : value
    }

    private func getRamUsed() -> Int64 {
        var taskInfo = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &taskInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }

        guard result == KERN_SUCCESS else { return 0 }
        return Int64(taskInfo.phys_footprint)
    }

    private func getDiskSpace() -> (free: Int64, total: Int64) {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!

        do {
            // `volumeAvailableCapacity` / `volumeTotalCapacity` already report
            // bytes, so no unit conversion is needed.
            let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
            let free = Int64(values.volumeAvailableCapacity ?? 0)
            let total = Int64(values.volumeTotalCapacity ?? 0)
            return (free, total)
        } catch {
            return (0, 0)
        }
    }
}