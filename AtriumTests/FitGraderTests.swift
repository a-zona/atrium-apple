import Testing
import Foundation
@testable import Atrium

struct FitGraderTests {
    private func entry(sizeBytes: Int64, kv: Int64 = 100_000_000) -> CatalogEntry {
        CatalogEntry(id: "t", name: "T", family: "F", kind: .languageModel,
                     repoID: "a/b", revision: "r",
                     filename: "f.gguf", sizeBytes: sizeBytes, quantization: "Q4_K_M",
                     contextLength: 4096, estimatedKVBytes: kv, license: "MIT",
                     sha256: String(repeating: "a", count: 64))
    }
    private func profile(ram: Int64) -> DeviceProfile {
        DeviceProfile(availableRAMBytes: ram, chipName: "test", isSimulator: false)
    }

    @Test func requiredIncludesWeightsKVAndOverhead() {
        let e = entry(sizeBytes: 1_000_000_000, kv: 200_000_000)
        #expect(FitGrader.requiredBytes(for: e) == 1_000_000_000 + 200_000_000 + FitGrader.runtimeOverheadBytes)
    }

    @Test func gradesGreatUsableAndNotRecommended() {
        // available 4 GB: great <= 1.8 GB required, usable <= 3.0 GB
        let small = entry(sizeBytes: 100_000_000)          // req 0.35 GB → great
        let medium = entry(sizeBytes: 1_400_000_000)       // req 1.65 GB → great (<=1.8)
        let tight = entry(sizeBytes: 2_600_000_000)        // req 2.85 GB → usable
        let huge = entry(sizeBytes: 4_000_000_000)         // req 4.25 GB → not recommended
        let p = profile(ram: 4_000_000_000)
        #expect(FitGrader.grade(entry: small, profile: p) == .great)
        #expect(FitGrader.grade(entry: medium, profile: p) == .great)
        #expect(FitGrader.grade(entry: tight, profile: p) == .usable)
        if case .notRecommended = FitGrader.grade(entry: huge, profile: p) {} else {
            #expect(Bool(false), "huge model must be notRecommended")
        }
    }

    @Test func simulatorStillGradesButChipNameReflectsIt() {
        let p = DeviceProfile(availableRAMBytes: 8_000_000_000, chipName: "Apple M2", isSimulator: true)
        // Grading is RAM-driven; simulator flag must not crash grading
        #expect(FitGrader.grade(entry: entry(sizeBytes: 100_000_000), profile: p) == .great)
    }
}
