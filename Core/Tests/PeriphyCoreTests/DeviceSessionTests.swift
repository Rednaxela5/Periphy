import XCTest
@testable import PeriphyCore

final class DeviceSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testDongleThenCableThenUnplugged() throws {
        var session = DeviceSession(profile: try aj179())
        XCTAssertEqual(session.status(at: start).name, "Mouse (not connected)")

        _ = session.setPresent(.receiver, true, at: start)
        _ = session.receive(bytes("c0 01 4f 00"), at: start)
        var status = session.status(at: start)
        XCTAssertEqual(status.name, "AJAZZ AJ179 V2 MAX")
        XCTAssertEqual(status.id, "ID 249A:5C2F · via 2.4GHz receiver")
        XCTAssertEqual(status.title, "79%")
        XCTAssertEqual(status.dongle, "Dongle: connected")

        _ = session.setPresent(.usb, true, at: start)
        status = session.status(at: start + 60)
        XCTAssertEqual(status.id, "ID 248A:5D2E · USB-C")
        XCTAssertEqual(status.battery, "Battery: charging for 1 min")

        _ = session.setPresent(.usb, false, at: start + 60)
        XCTAssertEqual(session.status(at: start + 60).battery, "Battery: waiting for a reading")
    }

    func testWithoutTheDongleTheLastLevelAndNameStay() throws {
        var session = DeviceSession(profile: try aj179())
        _ = session.setPresent(.receiver, true, at: start)
        _ = session.receive(bytes("c0 01 4f 00"), at: start)
        _ = session.setPresent(.receiver, false, at: start)
        let status = session.status(at: start + 600)
        XCTAssertEqual(status.title, "79%")
        XCTAssertEqual(status.name, "AJAZZ AJ179 V2 MAX")
        XCTAssertEqual(status.id, "ID —")
        XCTAssertEqual(status.updated, "Updated: 10 min ago")
        XCTAssertEqual(status.connection, "Connection: waiting for the mouse")
        XCTAssertEqual(status.dongle, "Dongle: not found")
    }
}
