import XCTest
@testable import PeriphyCore

final class StatusTextTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let receiver = ConnectedDevice(connection: .receiver, name: "AJAZZ AJ179 V2 MAX",
                                           vendorID: 0x249A, productID: 0x5C2F)

    private func text(_ inputs: [BatteryState.Input], quirks: Set<Quirk> = [.chargingReportsFull],
                      device: ConnectedDevice? = nil, dongle: Bool = true, after seconds: TimeInterval = 0) -> StatusText {
        var state = BatteryState(quirks: quirks)
        for input in inputs { _ = state.apply(input, at: start) }
        return StatusText(display: state.display, device: device, donglePresent: dongle, now: start + seconds)
    }

    func testNothingConnected() {
        let status = text([], dongle: false)
        XCTAssertEqual(status.icon, .waiting)
        XCTAssertEqual(status.title, "–")
        XCTAssertEqual(status.name, "Mouse (not connected)")
        XCTAssertEqual(status.id, "ID —")
        XCTAssertEqual(status.battery, "Battery: waiting for a reading")
        XCTAssertEqual(status.updated, "Updated: never")
        XCTAssertEqual(status.dpi, "DPI: unknown")
        XCTAssertEqual(status.connection, "Connection: waiting for the mouse")
        XCTAssertEqual(status.dongle, "Dongle: not found")
    }

    func testWireless() {
        let status = text([.message(.battery(percent: 74, charging: false, online: true)),
                           .message(.dpi(dpi: 1200, stage: 3))], device: receiver, after: 300)
        XCTAssertEqual(status.icon, .level(74))
        XCTAssertEqual(status.title, "74%")
        XCTAssertEqual(status.name, "AJAZZ AJ179 V2 MAX")
        XCTAssertEqual(status.id, "ID 249A:5C2F · via 2.4GHz receiver")
        XCTAssertEqual(status.battery, "Battery: 74%")
        XCTAssertEqual(status.updated, "Updated: 5 min ago")
        XCTAssertEqual(status.dpi, "DPI: 1200 (stage 3)")
        XCTAssertEqual(status.connection, "Connection: wireless (2.4GHz)")
        XCTAssertEqual(status.dongle, "Dongle: connected")
        XCTAssertEqual(status.row, "AJAZZ AJ179 V2 MAX   74%")
        XCTAssertEqual(status.details.map(\.text), [
            "ID 249A:5C2F · via 2.4GHz receiver", "Battery: 74%", "Updated: 5 min ago", "DPI: 1200 (stage 3)",
            "Connection: wireless (2.4GHz)", "Dongle: connected",
        ])
        XCTAssertEqual(status.details.map(\.isPrimary), [false, true, false, false, true, false])
    }

    func testAsleepKeepsTheLevel() {
        let status = text([.message(.battery(percent: 74, charging: false, online: true)),
                           .message(.battery(percent: 74, charging: false, online: false))])
        XCTAssertEqual(status.icon, .level(74))
        XCTAssertEqual(status.connection, "Connection: wireless, mouse asleep")
    }

    func testChargingOnTheCableShowsNoNumber() {
        let device = ConnectedDevice(connection: .usb, name: "AJAZZ AJ179 V2 MAX", vendorID: 0x248A, productID: 0x5D2E)
        let status = text([.wiredPresent(true)], device: device, after: 3900)
        XCTAssertEqual(status.icon, .charging(level: nil))
        XCTAssertEqual(status.title, "")
        XCTAssertEqual(status.value, "charging")
        XCTAssertEqual(status.id, "ID 248A:5D2E · USB-C")
        XCTAssertEqual(status.battery, "Battery: charging for 1 h 5 min")
        XCTAssertEqual(status.connection, "Connection: wired (USB-C), charging")
    }

    func testChargingWithARealLevel() {
        let status = text([.message(.battery(percent: 40, charging: true, online: true))], quirks: [], after: 60)
        XCTAssertEqual(status.icon, .charging(level: 40))
        XCTAssertEqual(status.title, "40%")
        XCTAssertEqual(status.battery, "Battery: charging for 1 min, 40%")
    }

    func testBluetoothWithoutIDs() {
        let status = text([.bluetoothLevel(62)], device: .init(connection: .bluetooth, name: "AJ179 V2 MAX"))
        XCTAssertEqual(status.icon, .level(62))
        XCTAssertEqual(status.id, "ID — · Bluetooth")
        XCTAssertEqual(status.connection, "Connection: Bluetooth")
    }

    func testTimes() {
        func age(_ seconds: TimeInterval) -> String { StatusText.age(of: start, at: start + seconds) }
        XCTAssertEqual(age(-100), "just now")
        XCTAssertEqual(age(59), "just now")
        XCTAssertEqual(age(60), "1 min ago")
        XCTAssertEqual(age(3599), "59 min ago")
        XCTAssertEqual(age(3600), "1 h ago")
        XCTAssertEqual(age(47 * 3600), "47 h ago")
        XCTAssertEqual(age(48 * 3600), "2 days ago")
        XCTAssertEqual(StatusText.duration(from: start, to: start + 3599), "59 min")
        XCTAssertEqual(StatusText.duration(from: start, to: start + 7200), "2 h 0 min")
    }
}
