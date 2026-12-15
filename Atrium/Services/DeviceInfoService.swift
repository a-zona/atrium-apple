import Foundation
import Darwin
import Metal
import os

/// A snapshot of device hardware info gathered by `DeviceInfoService`.
struct DeviceInfo: Sendable {
    let cpuType: String
    /// Metal device name (e.g. "Apple A18 Pro GPU"); nil when no Metal device
    /// is enumerable. NPU/ANE intentionally absent — no public iOS API.
    let gpuName: String?
    let coreCount: Int
    let ramTotal: Int64  // bytes
    let ramUsed: Int64  // bytes — this process's phys_footprint (what the badge shows as "used")
    let ramAvailable: Int64  // bytes this process may still allocate before jetsam
    let diskFree: Int64  // bytes
    let diskTotal: Int64 // bytes
}

/// Gathers static-ish device info (CPU, cores, RAM, disk) for the device info
/// section and resource badge. All APIs work on both simulator and device;
/// failures degrade gracefully (defaults rather than traps).
struct DeviceInfoService: Sendable {
    func getDeviceInfo() -> DeviceInfo {
        let cpuType = getCpuType()
        let gpuName = getGPUName()
        let coreCount = ProcessInfo.processInfo.activeProcessorCount
        let ramTotal = Int64(ProcessInfo.processInfo.physicalMemory)
        let ramUsed = getRamUsed()
        let ramAvailable = getRamAvailable()
        let (diskFree, diskTotal) = getDiskSpace()

        return DeviceInfo(
            cpuType: cpuType,
            gpuName: gpuName,
            coreCount: coreCount,
            ramTotal: ramTotal,
            ramUsed: ramUsed,
            ramAvailable: ramAvailable,
            diskFree: diskFree,
            diskTotal: diskTotal
        )
    }

    // MARK: - Private helpers

    private func getCpuType() -> String {
        // `machdep.cpu.brand_string` is primarily a macOS sysctl and is commonly
        // unavailable on physical iOS devices, so fall back to `hw.machine`
        // (e.g. "iPhone17,2") which is present on both, and map it to the
        // marketing chip name (e.g. "A18 Pro") for display.
        if let brand = sysctlString("machdep.cpu.brand_string") {
            return brand
        }
        if let machine = sysctlString("hw.machine") {
            return chipName(for: machine)
        }
        return "Unknown"
    }

    private func getGPUName() -> String? {
        MTLCopyAllDevices().first?.name
    }

    /// Hardware identifier (`hw.machine`) to marketing chip name table,
    /// grouped by product family and ordered newest-first within each family.
    private static let chipNameMapping: [String: String] = [
        // iPhone
        "iPhone17,4": "A18",
        "iPhone17,3": "A18",
        "iPhone17,2": "A18 Pro",
        "iPhone17,1": "A18 Pro",
        "iPhone16,2": "A17 Pro",
        "iPhone16,1": "A17 Pro",
        "iPhone15,4": "A16 Bionic",
        "iPhone15,3": "A16 Bionic",
        "iPhone14,4": "A15 Bionic",
        "iPhone14,3": "A15 Bionic",
        // iPad
        "iPad15,6": "Apple M3",
        "iPad15,5": "Apple M3",
        "iPad15,4": "Apple M3",
        "iPad15,3": "Apple M3",
        "iPad14,4": "Apple M2",
        "iPad14,3": "Apple M2",
        // Mac (unlikely on iOS but include for completeness)
        "Mac15,1": "Apple M3",
        "Mac14,2": "Apple M2 Pro",
    ]

    /// Maps a hardware identifier (the `hw.machine` sysctl value, e.g.
    /// "iPhone17,2") to its marketing chip name (e.g. "A18 Pro"). Unknown
    /// identifiers fall back to the identifier itself so the value stays
    /// informative on future hardware.
    func chipName(for identifier: String) -> String {
        Self.chipNameMapping[identifier] ?? identifier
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

    /// The memory this process may still allocate before the jetsam limiter
    /// acts — the figure that actually predicts whether a model will load,
    /// unlike phys_footprint/physicalMemory which says nothing about headroom.
    private func getRamAvailable() -> Int64 {
        Int64(os_proc_available_memory())
    }

    /// This process's current memory footprint (`phys_footprint`) — the figure
    /// the RAM badge shows as "used". Distinct from headroom: the footprint is
    /// what Atrium occupies right now, not what's left before jetsam.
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