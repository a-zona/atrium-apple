import Foundation
import Testing
@testable import Atrium

/// Scripted tick provider for the monitor tests: hands out a fixed sequence of
/// samples (or nils), one per `next()` call, thread-safely.
private final class ScriptedCPUProvider: @unchecked Sendable {
    private let lock = NSLock()
    private let samples: [CPUTicks?]
    private var index = 0

    init(_ samples: [CPUTicks?]) {
        self.samples = samples
    }

    func next() -> CPUTicks? {
        lock.lock()
        defer { lock.unlock() }
        guard index < samples.count else { return nil }
        let sample = samples[index]
        index += 1
        return sample
    }
}

struct CPUUsageMonitorTests {
    private static let t1 = CPUTicks(user: 100, system: 50, idle: 800, nice: 10)
    private static let t2 = CPUTicks(user: 200, system: 100, idle: 1600, nice: 20)
    private static let t3 = CPUTicks(user: 400, system: 150, idle: 2000, nice: 25)

    // MARK: - CPUUsageMath

    @Test func mathComputesBusyFraction() {
        let previous = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let current = CPUTicks(user: 300, system: 100, idle: 600, nice: 0)

        let result = CPUUsageMath.usage(previous: previous, current: current)

        // totalΔ = 300 + 100 + 600 + 0 = 1000, idleΔ = 600 → 1 − 600/1000 = 0.4
        #expect(result != nil)
        #expect(abs(result! - 0.4) < 0.0001)
    }

    @Test func mathReturnsNilOnZeroDelta() {
        let ticks = CPUTicks(user: 100, system: 50, idle: 800, nice: 10)

        #expect(CPUUsageMath.usage(previous: ticks, current: ticks) == nil)
    }

    @Test func mathClampsToUnitRange() {
        // Idle ticks DECREASE between samples (negative idleΔ) while the other
        // buckets advance enough to keep totalΔ positive — the raw fraction
        // exceeds 1 and must clamp into 0...1.
        let previous = CPUTicks(user: 0, system: 0, idle: 1000, nice: 0)
        let current = CPUTicks(user: 1000, system: 500, idle: 900, nice: 0)

        let result = CPUUsageMath.usage(previous: previous, current: current)

        #expect(result != nil)
        #expect(result! >= 0.0)
        #expect(result! <= 1.0)
        #expect(result == 1.0)
    }

    // MARK: - CPUUsageMonitor

    @Test func monitorReturnsNilOnFirstSample() {
        let provider = ScriptedCPUProvider([Self.t1, Self.t2, Self.t3])
        let monitor = CPUUsageMonitor(provider: { provider.next() })

        #expect(monitor.usage() == nil, "First sample only establishes the baseline")
    }

    @Test func monitorUsesConsecutiveSamples() {
        let provider = ScriptedCPUProvider([Self.t1, Self.t2, Self.t3])
        let monitor = CPUUsageMonitor(provider: { provider.next() })

        _ = monitor.usage() // First sample: baseline only.

        let second = monitor.usage()
        let expectedSecond = CPUUsageMath.usage(previous: Self.t1, current: Self.t2)
        #expect(second != nil)
        #expect(abs(second! - expectedSecond!) < 0.0001)

        let third = monitor.usage()
        let expectedThird = CPUUsageMath.usage(previous: Self.t2, current: Self.t3)
        #expect(third != nil)
        #expect(abs(third! - expectedThird!) < 0.0001)
    }

    @Test func monitorKeepsPreviousOnNilSample() {
        let provider = ScriptedCPUProvider([nil, Self.t1, Self.t2])
        let monitor = CPUUsageMonitor(provider: { provider.next() })

        #expect(monitor.usage() == nil, "Failed sample: no baseline yet")
        #expect(
            monitor.usage() == nil,
            "First successful sample establishes the baseline — the nil did not consume it"
        )

        let third = monitor.usage()
        let expected = CPUUsageMath.usage(previous: Self.t1, current: Self.t2)
        #expect(third != nil)
        #expect(abs(third! - expected!) < 0.0001)
    }
}
