import Foundation

enum DeviceFit: Sendable, Equatable {
    case great
    case usable
    case notRecommended(String)
}

/// Heuristic device-fit grading (spec §4.2). Not a benchmark: an approximate
/// memory budget check that keeps the default model choice safe.
///
/// required = weights + KV-cache estimate + runtime overhead
/// great:        required <= 45% of total RAM
/// usable:       required <= 75% of total RAM
/// notRecommended: otherwise
///
/// File-size grading (no catalog metadata) substitutes a nominal KV allowance
/// for the catalog's per-model estimate.
enum FitGrader {
    /// llama.cpp runtime, Metal buffers, tokenizers, KV fragmentation headroom.
    static let runtimeOverheadBytes: Int64 = 250_000_000

    /// Nominal 4K-context KV cache for the 7–9B model class. Larger models are
    /// dominated by file size; smaller ones grade slightly conservative (safe side).
    static let nominalKVBytes: Int64 = 512_000_000

    static func requiredBytes(for entry: CatalogEntry) -> Int64 {
        entry.sizeBytes + entry.estimatedKVBytes + runtimeOverheadBytes
    }

    static func grade(entry: CatalogEntry, profile: DeviceProfile) -> DeviceFit {
        grade(requiredBytes: requiredBytes(for: entry), totalRAMBytes: profile.totalRAMBytes)
    }

    /// Grades an arbitrary file (e.g. a search result) by size alone.
    static func grade(fileSizeBytes: Int64, profile: DeviceProfile) -> DeviceFit {
        grade(requiredBytes: fileSizeBytes + runtimeOverheadBytes + nominalKVBytes,
              totalRAMBytes: profile.totalRAMBytes)
    }

    /// Grades against TOTAL device RAM (#20): a stable hardware fact, so
    /// recommendations don't fluctuate with other apps' memory use. The
    /// load-time "model too large" error remains the per-process safety net.
    static func grade(requiredBytes: Int64, totalRAMBytes: Int64) -> DeviceFit {
        if requiredBytes * 100 <= Int64(45) * totalRAMBytes { return .great }
        if requiredBytes * 100 <= Int64(75) * totalRAMBytes { return .usable }
        let neededMB = requiredBytes / 1_000_000
        let totalMB = totalRAMBytes / 1_000_000
        return .notRecommended("Needs ~\(neededMB) MB; this device has ~\(totalMB) MB RAM")
    }
}
