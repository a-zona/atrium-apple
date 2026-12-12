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
/// great:        required <= 45% of available RAM
/// usable:       required <= 75% of available RAM
/// notRecommended: otherwise
enum FitGrader {
    /// llama.cpp runtime, Metal buffers, tokenizers, KV fragmentation headroom.
    static let runtimeOverheadBytes: Int64 = 250_000_000

    static func requiredBytes(for entry: CatalogEntry) -> Int64 {
        entry.sizeBytes + entry.estimatedKVBytes + runtimeOverheadBytes
    }

    static func grade(entry: CatalogEntry, profile: DeviceProfile) -> DeviceFit {
        let required = requiredBytes(for: entry)
        let available = profile.availableRAMBytes
        if required * 100 <= Int64(45) * available { return .great }
        if required * 100 <= Int64(75) * available { return .usable }
        let neededMB = required / 1_000_000
        let availableMB = available / 1_000_000
        return .notRecommended("Needs ~\(neededMB) MB; ~\(availableMB) MB available")
    }
}
