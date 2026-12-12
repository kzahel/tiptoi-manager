import PenLibraryCore
import XCTest

final class DeviceUsbConnectorTests: XCTestCase {
    func testLightningIPhones() {
        assertConnectors(.lightning, ["iPhone5,1", "iPhone14,6", "iPhone14,7", "iPhone14,8", "iPhone15,2", "iPhone15,3"])
    }

    func testUsbCIPhones() {
        assertConnectors(.usbC, ["iPhone15,4", "iPhone15,5", "iPhone15,6", "iPhone16,1", "iPhone17,1", "iPhone18,1", "iPhone19,1"])
    }

    func testLightningIPads() {
        assertConnectors(.lightning, [
            "iPad2,5", "iPad2,7", "iPad3,4", "iPad3,6", "iPad4,1", "iPad7,11",
            "iPad11,1", "iPad11,4", "iPad11,6", "iPad11,7", "iPad12,1", "iPad12,2",
        ])
    }

    func testThirtyPinDevicesAreUnknown() {
        assertConnectors(.unknown, [
            "iPhone1,1", "iPhone4,1", "iPad1,1", "iPad2,1", "iPad2,4", "iPad3,1", "iPad3,3",
        ])
    }

    func testUsbCIPads() {
        assertConnectors(.usbC, ["iPad8,1", "iPad13,1", "iPad13,18", "iPad14,1", "iPad16,3", "iPad20,1"])
    }

    func testIPods() {
        assertConnectors(.lightning, ["iPod5,1", "iPod7,1", "iPod9,1"])
        assertConnectors(.unknown, ["iPod4,1"])
    }

    func testUnknownModelsAndSimulator() {
        assertConnectors(.unknown, ["iPhone15,1", "iPad9,1", "iPad10,1", "arm64", "x86_64", "i386", "Mac14,6", "Watch7,1"])
    }

    func testMalformedIdentifiers() {
        assertConnectors(.unknown, [
            "", "iPhone", "iPhone14", "iPhone14,", "iPhone,6", "iPhone14.6", "iPhone14,6,1",
            "iPhone0,6", "iPhone14,0", "iPhone014,6", "iPhone14,06", "iPhone+14,6", "iPad-12,1",
            "iPhone１４,6", "iphone14,6", " iPhone14,6", "iPhone14,6\n", "iPhone14,6\0",
            "iPhone99999999999999999999,6", "iPhone14,99999999999999999999",
        ])
    }

    func testCurrentUsesUnameIdentifier() {
        let identifier = DeviceUsbConnector.currentMachineIdentifier
        XCTAssertFalse(identifier.isEmpty)
        XCTAssertFalse(identifier.contains("\0"))
        XCTAssertEqual(DeviceUsbConnector.current, DeviceUsbConnector.classify(machineIdentifier: identifier))
    }

    private func assertConnectors(
        _ expected: DeviceUsbConnector,
        _ identifiers: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for identifier in identifiers {
            XCTAssertEqual(DeviceUsbConnector.classify(machineIdentifier: identifier), expected, identifier.debugDescription, file: file, line: line)
        }
    }
}
