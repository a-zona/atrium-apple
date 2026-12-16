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
        DeviceProfile(totalRAMBytes: ram, chipName: "test", isSimulator: false)
    }

    @Test func requiredIncludesWeightsKVAndOverhead() {
        let e = entry(sizeBytes: 1_000_000_000, kv: 200_000_000)
        #expect(FitGrader.requiredBytes(for: e) == 1_000_000_000 + 200_000_000 + FitGrader.runtimeOverheadBytes)
    }

    @Test func gradesGreatUsableAndNotRecommended() {
        // total 4 GB: great <= 1.8 GB required, usable <= 3.0 GB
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
        let p = DeviceProfile(totalRAMBytes: 8_000_000_000, chipName: "Apple M2", isSimulator: true)
        // Grading is RAM-driven; simulator flag must not crash grading
        #expect(FitGrader.grade(entry: entry(sizeBytes: 100_000_000), profile: p) == .great)
    }

    @Test func deviceProfileGradesAgainstTotalPhysicalMemory() {
        // #20: recommendations grade against TOTAL device RAM (a stable hardware
        // fact), not per-process available memory (which fluctuates with other
        // apps' usage). Pins the provider's memory source.
        #expect(DeviceProfileProvider.current().totalRAMBytes == Int64(ProcessInfo.processInfo.physicalMemory))
    }

    // MARK: file-size grading (search results without catalog KV metadata)

    @Test func fileGradingGreatBelowFortyFivePercent() {
        // required = 2.0 GB file + 0.25 GB overhead + 0.512 GB nominal KV = 2.762 GB
        // <= 45% of 8 GB (3.6 GB)
        #expect(FitGrader.grade(fileSizeBytes: 2_000_000_000, profile: profile(ram: 8_000_000_000)) == .great)
    }

    @Test func fileGradingUsableBelowSeventyFivePercent() {
        // required = 3.762 GB: > 3.6 GB (45%) and <= 6.0 GB (75%)
        #expect(FitGrader.grade(fileSizeBytes: 3_000_000_000, profile: profile(ram: 8_000_000_000)) == .usable)
    }

    @Test func fileGradingNotRecommendedAboveSeventyFivePercent() {
        // required = 6.762 GB > 6.0 GB (75%)
        if case .notRecommended = FitGrader.grade(fileSizeBytes: 6_000_000_000, profile: profile(ram: 8_000_000_000)) {} else {
            #expect(Bool(false), "6 GB file must be notRecommended")
        }
    }
}
