import Testing
@testable import Atrium

struct DeviceInfoServiceTests {
    @Test func getDeviceInfoReturnsValues() {
        let service = DeviceInfoService()
        let info = service.getDeviceInfo()

        #expect(info.cpuType != "")
        #expect(info.coreCount > 0)
        #expect(info.ramTotal > 0)
        #expect(info.ramUsed >= 0)
        #expect(info.diskFree > 0)
        #expect(info.diskTotal > 0)
    }
}