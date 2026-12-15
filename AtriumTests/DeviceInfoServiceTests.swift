import Testing
@testable import Atrium

struct DeviceInfoServiceTests {
    // Sanity ceiling: no real consumer device reports more than this. Guards
    // against unit errors (e.g. a stray * 1024 on an already-byte value, which
    // would inflate a disk reading into the hundreds of TB).
    private static let plausibleByteLimit: Int64 = 64 * 1024 * 1024 * 1024 * 1024 // 64 TiB

    @Test func getDeviceInfoReturnsValues() {
        let service = DeviceInfoService()
        let info = service.getDeviceInfo()

        #expect(info.cpuType != "")
        #expect(info.cpuType != "Unknown", "CPU type should resolve to a brand string or hw.machine on simulator and device")
        #expect(info.coreCount > 0)
        #expect(info.ramTotal > 0)
        #expect(info.ramAvailable <= info.ramTotal, "Available memory cannot exceed physical RAM")
        #expect(info.diskFree > 0)
        #expect(info.diskTotal > 0)

        // Free space can never exceed total capacity.
        #expect(info.diskFree <= info.diskTotal)

        // Values are reported in bytes; a sane device stays under the ceiling.
        #expect(info.ramTotal < Self.plausibleByteLimit)
        #expect(info.ramAvailable < Self.plausibleByteLimit)
        #expect(info.diskFree < Self.plausibleByteLimit)
        #expect(info.diskTotal < Self.plausibleByteLimit)
    }

    @Test func hardwareIdentifierMapsToChipName() {
        let service = DeviceInfoService()

        // Test known mappings
        #expect(service.chipName(for: "iPhone17,2") == "A18 Pro")
        #expect(service.chipName(for: "iPhone17,3") == "A18")
        #expect(service.chipName(for: "iPad15,4") == "Apple M3")
        #expect(service.chipName(for: "iPhone15,3") == "A16 Bionic")

        // Unknown identifiers should fall back to the identifier itself
        #expect(service.chipName(for: "iPhone99,99") == "iPhone99,99")
    }

    @Test func deviceInfoGPUNameIsNilOrNonEmpty() {
        let info = DeviceInfoService().getDeviceInfo()
        if let gpu = info.gpuName {
            #expect(!gpu.isEmpty)
        }
    }

    @Test func deviceInfoRamAvailableIsSane() {
        let info = DeviceInfoService().getDeviceInfo()
        #if targetEnvironment(simulator)
        // os_proc_available_memory() reports 0 on the simulator (no jetsam limit
        // there); positive headroom is a device behavior, confirmed in the device pass.
        #expect(info.ramAvailable >= 0)
        #else
        #expect(info.ramAvailable > 0)
        #endif
    }

    @Test func deviceInfoRamUsedIsSane() {
        // phys_footprint is the process's own memory; it is always present
        // (simulator included) and can never exceed physical RAM.
        let info = DeviceInfoService().getDeviceInfo()
        #expect(info.ramUsed >= 0)
        #expect(info.ramUsed <= info.ramTotal, "Footprint cannot exceed physical RAM")
    }
}
