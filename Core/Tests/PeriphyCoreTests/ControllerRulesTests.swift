import XCTest
@testable import PeriphyCore

final class ControllerRulesTests: XCTestCase {
    private let zikway = Gamepad(vendorID: 0x057E, productID: 0x2009, product: "Pro Controller", manufacturer: "Zikway")
    private let playStation = Gamepad(vendorID: 0x054C, productID: 0x09CC, product: "Wireless Controller",
                                      manufacturer: "Sony Computer Entertainment")
    private let pink = ControllerReading(name: "Gamesir Nova Lite Pink", category: "DualShock 4",
                                         level: 75, state: .onBattery)
    private let reason = "The receiver always says full. Bluetooth shows the real level."

    private func reading(_ name: String, _ category: String, _ level: Int? = 100,
                         _ state: ControllerReading.State = .charging) -> ControllerReading {
        .init(name: name, category: category, level: level, state: state)
    }

    private func bluetooth(_ name: String) -> Gamepad {
        .init(vendorID: 0x054C, productID: 0x09CC, product: name, isUSB: false)
    }

    private func rules(_ readings: [ControllerReading], _ gamepads: [Gamepad]) throws -> [Controller] {
        ControllerRules(profiles: try loadAll(Folders.profiles)).controllers(readings: readings, gamepads: gamepads)
    }

    // MARK: Real setups

    /// Three Nova Lite dongles, one Nova 2 Lite dongle and a Nova Lite on Bluetooth.
    /// GameController listed only one of the three identical dongles.
    func testTheTestSession() throws {
        let found = try rules([pink, reading("Pro Controller", "Switch Pro Controller"),
                               reading("Wireless Controller", "DualShock 4")],
                              [zikway, playStation, zikway, zikway])
        XCTAssertEqual(found.map(\.name), [
            "Gamesir Nova Lite Pink", "Wireless Controller (2.4GHz receiver)", "Pro Controller (2.4GHz receiver)",
            "Pro Controller (2.4GHz receiver)", "Pro Controller (2.4GHz receiver)",
        ])
        XCTAssertEqual(found.map(\.kind), ["DualShock 4", "DualShock 4", "Switch Pro Controller",
                                           "Switch Pro Controller", "Switch Pro Controller"])
        XCTAssertEqual(found.map(\.connection), [.bluetooth, .receiver, .receiver, .receiver, .receiver])
        XCTAssertEqual(found[0].battery, .level(75))
        for receiver in found.dropFirst() { XCTAssertEqual(receiver.battery, .notReported(reason: reason)) }
        XCTAssertEqual(Set(found.map(\.id)).count, 5)
    }

    /// The Bluetooth controller is listed as a gamepad too, but it is not a receiver.
    func testABluetoothGamepadIsNotCounted() throws {
        let blue = reading("Gamesir Nova Lite Blue", "DualShock 4", 55, .onBattery)
        let found = try rules([blue, reading("Wireless Controller", "DualShock 4")],
                              [playStation, bluetooth("Gamesir Nova Lite Blue")])
        XCTAssertEqual(found.map(\.name), ["Gamesir Nova Lite Blue", "Wireless Controller (2.4GHz receiver)"])
        XCTAssertEqual(found[0].vendorID, 0x054C)
        XCTAssertEqual(found[0].productID, 0x09CC)
    }

    // MARK: Which entry is the receiver

    func testABorrowedBluetoothNameIsReplaced() throws {
        let borrowed = reading("Gamesir Nova Lite Pink", "DualShock 4")
        XCTAssertEqual(try rules([borrowed], [playStation]).map(\.name), ["Wireless Controller (2.4GHz receiver)"])

        let both = try rules([borrowed, pink], [playStation, bluetooth("Gamesir Nova Lite Pink")])
        XCTAssertEqual(both.map(\.name), ["Gamesir Nova Lite Pink", "Wireless Controller (2.4GHz receiver)"])
        XCTAssertEqual(both[0].battery, .level(75))
    }

    func testABluetoothControllerChargingAt100IsNoReceiver() throws {
        let full = reading("Gamesir Nova Lite Pink", "DualShock 4", 100, .full)
        for readings in [[full, reading("Wireless Controller", "DualShock 4")], [full]] {
            let found = try rules(readings, [playStation, bluetooth("Gamesir Nova Lite Pink")])
            XCTAssertEqual(found.map(\.name), ["Gamesir Nova Lite Pink", "Wireless Controller (2.4GHz receiver)"])
            XCTAssertEqual(found[0].battery, .charging(level: 100, full: true))
            XCTAssertEqual(found[0].connection, .bluetooth)
        }
    }

    func testFullWithoutAUSBGamepadIsReal() throws {
        XCTAssertEqual(try rules([reading("Pro Controller", "Switch Pro Controller")], [playStation])[0].battery,
                       .charging(level: 100, full: false))
        XCTAssertEqual(try rules([reading("Pad", "Switch Pro Controller", 100, .onBattery)], [zikway]).map(\.connection),
                       [.bluetooth, .receiver], "on battery is not on USB")
    }

    func testAControllerChargingOnTheCableIsOneEntry() throws {
        let dualSense = Gamepad(vendorID: 0x054C, productID: 0x0CE6, product: "DualSense Wireless Controller")
        let found = try rules([reading("DualSense", "DualSense", 60)], [dualSense])
        XCTAssertEqual(found.map(\.connection), [.usb])
        XCTAssertEqual(found[0].battery, .charging(level: 60, full: false))

        // Listed first, but the receiver still gets its own gamepad.
        let two = try rules([reading("Pad", "DualShock 4", 60), reading("Wireless Controller", "DualShock 4")],
                            [playStation, playStation])
        XCTAssertEqual(two.map(\.connection), [.usb, .receiver])
    }

    func testAnotherKindOnUSBIsMatchedByName() throws {
        let pad = Gamepad(vendorID: 0x1234, productID: 0x5678, product: "Test Pad", manufacturer: "Test")
        XCTAssertEqual(try rules([reading("Test Pad", "HID", nil, .unknown)], [pad]).map(\.connection), [.usb])
        let missed = try rules([], [pad])
        XCTAssertEqual(missed.map(\.name), ["Test Pad (2.4GHz receiver)"])
        XCTAssertEqual(missed[0].kind, "Test")
        XCTAssertEqual(missed[0].battery, .notReported(reason: nil))
    }

    // MARK: Batteries, profiles and IDs

    func testNoReading() throws {
        XCTAssertEqual(try rules([reading("Pad", "Xbox One", nil, .unknown)], [])[0].battery, .notReported(reason: nil))
        XCTAssertEqual(try rules([reading("Pad", "Xbox One", 0, .unknown)], [])[0].battery, .notReported(reason: nil))
        XCTAssertEqual(try rules([reading("Pad", "Xbox One", 0, .onBattery)], [])[0].battery, .level(0))
    }

    func testTheManufacturerTellsAGenuineControllerApart() throws {
        var genuine = zikway
        genuine.manufacturer = "Nintendo Co., Ltd."
        XCTAssertEqual(try rules([], [zikway, genuine]).map(\.battery),
                       [.notReported(reason: nil), .notReported(reason: reason)])
        genuine.manufacturer = nil
        XCTAssertEqual(try rules([], [genuine])[0].battery, .notReported(reason: nil))
    }

    func testIDsStayTheSame() throws {
        let listed = try rules([pink, reading("Pro Controller", "Switch Pro Controller")], [zikway, zikway, playStation])
        XCTAssertEqual(listed.map(\.id), ["controller-Gamesir Nova Lite Pink-DualShock 4", "receiver-054C-09CC",
                                          "receiver-057E-2009", "receiver-057E-2009-2"])
        XCTAssertEqual(try rules([], [playStation, zikway, zikway]).map(\.id), Array(listed.map(\.id).dropFirst()))
    }

    func testSerialAndLocationMakeKeysStable() throws {
        var pad = bluetooth("Pad"), left = zikway, right = zikway
        pad.serial = "ab-cd"
        (left.locationID, right.locationID) = (0x100000, 0x200000)
        let on = ControllerReading(name: "Pad", category: "DualShock 4", level: 50, state: .onBattery)
        XCTAssertEqual(try rules([on], [right, pad, left]).map(\.id),
                       ["controller-serial-ab-cd", "receiver-057E-2009-location-100000", "receiver-057E-2009-location-200000"])
        XCTAssertEqual(try rules([], [right]).map(\.id), ["receiver-057E-2009-location-200000"])
    }

    // MARK: In the device list

    func testText() throws {
        var list = DeviceList(profiles: try loadAll(Folders.profiles))
        let start = Date(timeIntervalSince1970: 1_000_000)
        _ = list.setControllers(readings: [pink, reading("Wireless Controller", "DualShock 4"),
                                           reading("Pad", "Xbox One", 60)], gamepads: [playStation], at: start)
        let shown = list.visible(at: start).map(\.status)
        XCTAssertEqual(shown.map(\.row), ["Gamesir Nova Lite Pink   75%", "Pad   charging",
                                          "Wireless Controller (2.4GHz receiver)   n/a"])
        XCTAssertEqual(shown.map(\.icon), [.level(75), .charging(level: 60), .waiting])
        XCTAssertEqual(shown.map { $0.details.map(\.text) }, [
            ["Type: DualShock 4", "ID — · Bluetooth", "Battery: 75%", "Updated: just now", "Connection: Bluetooth"],
            ["Type: Xbox One", "ID — · Bluetooth", "Battery: charging, 60%", "Updated: just now", "Connection: Bluetooth"],
            ["Type: DualShock 4", "ID 054C:09CC · via 2.4GHz receiver", "Battery: not reported over the receiver", reason],
        ])
        XCTAssertEqual(list.primary(at: start)?.status.title, "75%")

        _ = list.setControllers(readings: [], gamepads: [playStation], at: start)
        XCTAssertEqual(list.primary(at: start)?.status.title, "n/a")
        _ = list.setControllers(readings: [], gamepads: [], at: start)
        XCTAssertEqual(list.visible(at: start).map(\.status.row), ["Mouse (not connected)   –"])
    }
}
