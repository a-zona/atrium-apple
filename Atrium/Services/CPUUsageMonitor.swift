import Foundation
import Darwin

/// A snapshot of system-wide CPU tick counters, as reported by the Mach
/// `HOST_CPU_LOAD_INFO` host statistic.
struct CPUTicks: Sendable, Equatable {
    var user: UInt32
    var system: UInt32
    var idle: UInt32
    var nice: UInt32
}

/// Pure delta math over two CPU tick snapshots — no I/O, fully testable.
enum CPUUsageMath {
    /// Busy fraction `1 − idleΔ/totalΔ` clamped to 0...1.
    /// Returns nil when totalΔ <= 0 (counters didn't advance, or went
    /// backwards overall).
    static func usage(previous: CPUTicks, current: CPUTicks) -> Double? {
        // Convert to Int64 BEFORE subtracting: plain UInt32 subtraction would
        // wrap around on negative deltas instead of producing a negative value.
        let userDelta = Int64(current.user) - Int64(previous.user)
        let systemDelta = Int64(current.system) - Int64(previous.system)
        let idleDelta = Int64(current.idle) - Int64(previous.idle)
        let niceDelta = Int64(current.nice) - Int64(previous.nice)

        let total = userDelta + systemDelta + idleDelta + niceDelta
        guard total > 0 else { return nil }

        let usage = 1.0 - Double(idleDelta) / Double(total)
        return min(1.0, max(0.0, usage))
    }
}

/// Lock-serialized CPU usage sampler: stores the previous tick snapshot and
/// computes the busy fraction between consecutive successful samples.
/// `@unchecked Sendable` is sound because every access to `previous` is
/// serialized by `lock` (mirrors the ContextCache pattern in LlamaEngine.swift).
final class CPUUsageMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private let provider: @Sendable () -> CPUTicks?
    private var previous: CPUTicks?

    init(provider: @escaping @Sendable () -> CPUTicks? = hostCPUTicks) {
        self.provider = provider
    }

    /// Busy fraction since the previous successful sample, or nil when there
    /// is no baseline yet (first sample, or every sample so far failed).
    /// A nil provider result leaves the baseline untouched.
    func usage() -> Double? {
        lock.lock()
        guard let current = provider() else {
            lock.unlock()
            return nil
        }
        let baseline = previous
        previous = current
        lock.unlock()

        guard let baseline else { return nil }
        return CPUUsageMath.usage(previous: baseline, current: current)
    }
}

/// System-wide CPU tick snapshot via `host_statistics(HOST_CPU_LOAD_INFO)`,
/// using the same rebound-pointer binding pattern as
/// `DeviceInfoService.getRamUsed()`'s `task_info` call. Returns nil when the
/// host call fails.
func hostCPUTicks() -> CPUTicks? {
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(
        MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
    )

    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
        }
    }

    guard result == KERN_SUCCESS else { return nil }
    return CPUTicks(
        user: info.cpu_ticks.0,   // CPU_STATE_USER
        system: info.cpu_ticks.1, // CPU_STATE_SYSTEM
        idle: info.cpu_ticks.2,   // CPU_STATE_IDLE
        nice: info.cpu_ticks.3    // CPU_STATE_NICE
    )
}
