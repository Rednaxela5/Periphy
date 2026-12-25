import XCTest
@testable import PeriphyCore

final class DeviceListTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let mouse = "ajazz-aj179-v2-max"
    private var list: DeviceList!

    override func setUpWithError() throws {
        list = DeviceList(profiles: try loadAll(Folders.profiles))
    }

    @discardableResult
    private func read(_ peripheral: String, _ name: String?, _ level: Int, type: DeviceType? = .keyboard,
                      ids: (Int, Int)? = nil, after seconds: TimeInterval = 0) -> String {
        list.bluetooth(.init(peripheralID: peripheral, name: name, type: type, vendorID: ids?.0,
                             productID: ids?.1, level: level), at: start + seconds).id
    }

    private func dongle(_ text: String, after seconds: TimeInterval = 0) {
        _ = list.update(mouse) { $0.setPresent(.receiver, true, at: start + seconds) }
        _ = list.update(mouse) { $0.receive(bytes(text), at: start + seconds) }
    }

    private func names() -> [String] { list.visible.map { $0.status(at: start).name } }
    private func primary() -> StatusText? { list.primary?.status(at: start) }

    // MARK: One mouse, three modes

    func testBluetoothJoinsTheProfile() throws {
        XCTAssertEqual(read("P1", "AJ179 V2 MAX", 62, type: .mouse, ids: (0x17EF, 0x61DC)), mouse)
        XCTAssertEqual(list.sessions.count, 1)
        let status = try XCTUnwrap(primary())
        XCTAssertEqual(status.name, "AJAZZ AJ179 V2 MAX")
        XCTAssertEqual(status.id, "ID 17EF:61DC · Bluetooth")
        XCTAssertEqual(status.title, "62%")
        XCTAssertEqual(status.connection, "Connection: Bluetooth")
        XCTAssertEqual(status.dongle, "Dongle: not found")
    }

    func testWiredThenBluetoothThenDongle() {
        dongle("c0 01 4f 00")
        XCTAssertEqual(primary()?.id, "ID 249A:5C2F · via 2.4GHz receiver")
        read("P1", "AJ179 V2 MAX", 62, type: .mouse)
        XCTAssertEqual(primary()?.id, "ID — · Bluetooth")
        XCTAssertEqual(primary()?.title, "62%")
        dongle("c0 00 4f 00")  // the dongle repeats an old value
        XCTAssertEqual(primary()?.title, "62%")
        _ = list.update(mouse) { $0.setPresent(.usb, true, at: start) }
        XCTAssertEqual(primary()?.id, "ID 248A:5D2E · USB-C")
        XCTAssertEqual(primary()?.icon, .charging(level: nil))
    }

    func testTheMouseKeepsItsLevelAfterBluetooth() {
        read("P1", "AJ179 V2 MAX", 62, type: .mouse)
        XCTAssertEqual(list.bluetoothGone(peripheralID: "P1", at: start), mouse)
        XCTAssertEqual(primary()?.title, "62%")
        XCTAssertEqual(primary()?.connection, "Connection: waiting for the mouse")
        XCTAssertNil(list.bluetoothGone(peripheralID: "P1", at: start), "gone twice")
    }

    func testASecondMouseOfTheSameKindGetsItsOwnEntry() {
        read("P1", "AJ179 V2 MAX", 62, type: .mouse)
        XCTAssertEqual(read("P2", "AJ179 V2 MAX", 30, type: .mouse), "bluetooth-P2")
        XCTAssertEqual(read("P1", "AJ179 V2 MAX", 61, type: .mouse), mouse)
        XCTAssertEqual(list.visible.map { $0.state.display.level }, [61, 30])
    }

    func testANameThatFitsTwoProfilesJoinsNeither() throws {
        let connections = #"{"bluetooth": {"match": {"nameContains": "Twin"}, "battery": "standard"}}"#
        // Without a receiver there can be no samples, so `makeProfile` does not fit.
        func profile(_ id: String) throws -> Profile {
            try decode(Profile.self, """
            {"schema": 1, "id": "\(id)", "name": "\(id)", "brand": "T", "type": "mouse", "status": "untested",
             "access": "read-only", "connections": \(connections)}
            """)
        }
        list = DeviceList(profiles: [try profile("a"), try profile("b")])
        XCTAssertEqual(read("P1", "Twin Mouse", 50), "bluetooth-P1")
    }

    // MARK: Devices without a profile

    func testOtherDevicesComeAndGo() {
        XCTAssertEqual(names(), ["Mouse: not connected"])
        read("P2", "RK84 5.0", 100, ids: (0x258A, 0x1234))
        XCTAssertEqual(names(), ["RK84 5.0"])
        read("P3", "Another Keyboard", 80)
        read("P4", nil, 70, type: nil)
        dongle("c0 01 4f 00")
        XCTAssertEqual(names(), ["AJAZZ AJ179 V2 MAX", "Another Keyboard", "Bluetooth device", "RK84 5.0"])

        let keyboard = list.visible[3].status(at: start)
        XCTAssertEqual(keyboard.id, "ID 258A:1234 · Bluetooth")
        XCTAssertEqual(keyboard.type, .keyboard)
        XCTAssertNil(keyboard.dpi)
        XCTAssertNil(keyboard.dongle)

        _ = list.bluetoothGone(peripheralID: "P2", at: start)
        XCTAssertEqual(names(), ["AJAZZ AJ179 V2 MAX", "Another Keyboard", "Bluetooth device"])
    }

    // MARK: The menu bar icon

    func testTheLowestLevelIsPrimary() {
        dongle("c0 01 4f 00")
        read("P2", "RK84 5.0", 100)
        XCTAssertEqual(primary()?.title, "79%")
        read("P2", "RK84 5.0", 40)
        XCTAssertEqual(primary()?.name, "RK84 5.0")
        read("P2", "RK84 5.0", 79)
        XCTAssertEqual(primary()?.name, "AJAZZ AJ179 V2 MAX", "the first wins a tie")
    }

    func testAChargingDeviceIsPrimaryOnlyWithoutARealLevel() {
        _ = list.update(mouse) { $0.setPresent(.usb, true, at: start) }
        XCTAssertEqual(primary()?.icon, .charging(level: nil))
        read("P2", "RK84 5.0", 80)
        XCTAssertEqual(primary()?.title, "80%")
    }

    func testAnOldLevelDoesNotHoldTheIcon() {
        dongle("c0 01 0a 00")
        _ = list.update(mouse) { $0.setPresent(.receiver, false, at: start) }
        XCTAssertEqual(primary()?.title, "10%", "the last known level, with nothing connected")
        read("P2", "RK84 5.0", 80)
        XCTAssertEqual(primary()?.title, "80%")
    }

    // MARK: Decoding

    func testPnPID() {
        XCTAssertEqual(PnPID(bytes("02 ef 17 dc 61 01 00")).map { [$0.source, $0.vendorID, $0.productID] },
                       [2, 0x17EF, 0x61DC])
        XCTAssertNotNil(PnPID(bytes("02 ef 17 dc 61")))
        XCTAssertNil(PnPID(bytes("02 ef 17 dc")))
    }

    func testDeviceTypeFromUsages() {
        func type(_ usages: (Int, Int)...) -> DeviceType? {
            DeviceType(primaryUsages: usages.map { .init(page: $0.0, usage: $0.1) })
        }
        XCTAssertEqual(type((1, 2)), .mouse)
        XCTAssertEqual(type((1, 2), (1, 6)), .keyboard)
        XCTAssertEqual(type((1, 6), (1, 5)), .controller)
        XCTAssertNil(type((12, 1)))
        XCTAssertNil(type())
    }

    func testSavingCanWaitOnlyForTheTime() {
        var state = BatteryState()
        _ = state.apply(.bluetoothLevel(60), at: start)
        let before = state.saved
        _ = state.apply(.bluetoothLevel(60), at: start + 3)
        XCTAssertNotEqual(state.saved, before)
        XCTAssertTrue(state.saved.isSameApartFromTime(as: before))
        _ = state.apply(.bluetoothLevel(59), at: start + 6)
        XCTAssertFalse(state.saved.isSameApartFromTime(as: before))
    }
}
