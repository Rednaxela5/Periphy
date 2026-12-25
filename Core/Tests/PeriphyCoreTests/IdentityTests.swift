import XCTest
@testable import PeriphyCore

final class IdentityTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let mouse = "ajazz-aj179-v2-max"
    private let dongle = USBDevice(key: "receiver-249A-5C2F-location-143300", name: "Wireless-Receiver")
    private let cable = USBDevice(key: "usb-248A-5D2E-serial-1", name: "AJAZZ AJ179 V2 MAX")
    private var list: DeviceList!

    override func setUpWithError() throws { try restart(.init()) }

    /// A new launch with these settings.
    private func restart(_ settings: AppSettings) throws {
        list = DeviceList(profiles: try loadAll(Folders.profiles), settings: settings)
    }

    @discardableResult
    private func usb(_ kind: ConnectionKind, _ device: USBDevice?) -> [DeviceNotice] {
        list.usb(mouse, kind, device, at: start)
    }

    @discardableResult
    private func bluetooth(_ id: String, _ name: String? = "AJ179 V2 MAX", _ level: Int = 60) -> [DeviceNotice] {
        list.bluetooth(.init(peripheralID: id, name: name, type: .mouse, level: level), at: start)
    }

    private func names() -> [String] { list.visible(at: start).map(\.status.name) }
    private func ids() -> [String] { list.visible(at: start).map(\.id) }

    // MARK: Keys

    func testKeys() {
        func usb(_ serial: String?, _ location: Int?) -> String {
            DeviceKey.usb(vendorID: 0x248A, productID: 0x5D2E, serial: serial, locationID: location)
        }
        XCTAssertEqual(usb("A1", 0x143300), "usb-248A-5D2E-serial-A1")
        XCTAssertEqual(usb(" ", 0x143300), "usb-248A-5D2E-location-143300")
        XCTAssertEqual(usb(nil, nil), "usb-248A-5D2E")
        XCTAssertEqual(DeviceKey.receiver(vendorID: 0x249A, productID: 0x5C2F, locationID: 0x143300), dongle.key)
    }

    // MARK: Names

    func testTheReceiverNameIsShownUntilTheMouseHasOne() throws {
        usb(.receiver, dongle)
        XCTAssertEqual(names(), ["Wireless-Receiver"])
        XCTAssertEqual(list.visible(at: start)[0].status.id, "ID 249A:5C2F · via 2.4GHz receiver")

        bluetooth("P1")
        XCTAssertEqual(names(), ["AJ179 V2 MAX"])
        list.bluetoothGone(peripheralID: "P1", at: start)
        XCTAssertEqual(names(), ["AJ179 V2 MAX"], "learned over Bluetooth")

        usb(.usb, cable)
        XCTAssertEqual(names(), ["AJAZZ AJ179 V2 MAX"])
        usb(.usb, nil)
        XCTAssertEqual(names(), ["AJAZZ AJ179 V2 MAX"], "the wired name goes first")
        bluetooth("P1")
        XCTAssertEqual(names(), ["AJ179 V2 MAX"], "the name of the connection in use")

        XCTAssertEqual(list.settings.devices[mouse]?.keys, [dongle.key, "bluetooth-P1", cable.key])
        try restart(list.settings)
        usb(.receiver, dongle)
        XCTAssertEqual(names(), ["AJAZZ AJ179 V2 MAX"], "remembered after a restart")
    }

    func testACustomNameIsShownEverywhere() throws {
        usb(.receiver, dongle)
        list.rename(mouse, to: " Desk Mouse ")
        XCTAssertEqual(names(), ["Desk Mouse"])
        bluetooth("P1")
        XCTAssertEqual(names(), ["Desk Mouse"])
        XCTAssertEqual(bluetooth("P1", "AJ179 V2 MAX", 10).map(\.name), ["Desk Mouse"])
        list.rename(mouse, to: "  ")
        XCTAssertEqual(names(), ["AJ179 V2 MAX"])
    }

    // MARK: Two mice of the same kind

    func testTheSecondMouseStaysSeparateWhicheverComesFirst() throws {
        bluetooth("P1")
        bluetooth("P2")
        XCTAssertEqual(ids(), [mouse, "bluetooth-P2"])

        try restart(list.settings)
        bluetooth("P2")
        XCTAssertEqual(ids(), ["bluetooth-P2"])
        bluetooth("P1")
        XCTAssertEqual(ids(), [mouse, "bluetooth-P2"])
    }

    func testAMousePairedAgainKeepsItsDevice() throws {
        bluetooth("P1")
        list.rename(mouse, to: "Desk Mouse")
        list.bluetoothGone(peripheralID: "P1", at: start)
        bluetooth("P9")
        XCTAssertEqual(ids(), [mouse])
        XCTAssertEqual(names(), ["Desk Mouse"])
    }

    // MARK: Choices

    func testThresholdAndReminderPerDevice() throws {
        usb(.receiver, dongle)
        list.setLowBatteryThreshold(mouse, 50)
        list.setChargeReminderHours(mouse, 1)
        try restart(list.settings)
        XCTAssertEqual(bluetooth("P1", "AJ179 V2 MAX", 50).map(\.notice), [.lowBattery(percent: 50)])
        usb(.usb, cable)
        func tick(_ seconds: Double) -> [BatteryState.Notice] {
            list.update(mouse) { $0.tick(at: start + seconds) }.map(\.notice)
        }
        XCTAssertEqual(tick(3599), [])
        XCTAssertEqual(tick(3600), [.chargeReminder(since: start)])

        let pad = ControllerReading(name: "Pad", category: "DualShock 4", level: 40, state: .onBattery)
        XCTAssertEqual(list.setControllers(readings: [pad], gamepads: [], at: start), [])
        list.setLowBatteryThreshold("controller-Pad-DualShock 4", 45)
        list.rename("controller-Pad-DualShock 4", to: "Mine")
        let notices = list.setControllers(readings: [pad], gamepads: [], at: start)
        XCTAssertEqual(notices.map(\.name), ["Mine"])
        XCTAssertEqual(list.setControllers(readings: [pad], gamepads: [], at: start), [])
    }

    func testAPinnedDeviceHoldsTheIconWhileItIsListed() {
        bluetooth("P1", "AJ179 V2 MAX", 30)
        bluetooth("K", "RK84 5.0", 90)
        XCTAssertEqual(list.primary(at: start)?.id, mouse)
        list.pin("bluetooth-K")
        XCTAssertEqual(list.primary(at: start)?.id, "bluetooth-K")
        list.bluetoothGone(peripheralID: "K", at: start)
        XCTAssertEqual(list.primary(at: start)?.id, mouse, "automatic while it is away")
        XCTAssertEqual(list.options().map(\.name), ["AJ179 V2 MAX", "RK84 5.0"], "still in the settings")
        bluetooth("K", "RK84 5.0", 90)
        XCTAssertEqual(list.primary(at: start)?.id, "bluetooth-K")

        list.pin(mouse)
        list.bluetoothGone(peripheralID: "P1", at: start)
        XCTAssertEqual(list.primary(at: start)?.id, mouse, "a known mouse keeps its last level")
        list.pin(nil)
        XCTAssertEqual(list.primary(at: start)?.id, "bluetooth-K")
    }

    func testOptionsHideWhatCannotWork() {
        bluetooth("P1")
        bluetooth("K", "RK84 5.0", 90)
        _ = list.setControllers(readings: [], gamepads: [.init(vendorID: 0x057E, productID: 0x2009, product: "Pro")],
                                at: start)
        let options = list.options()
        XCTAssertEqual(options.map(\.lowBatteryThreshold), [20, 20, nil])
        XCTAssertEqual(options.map(\.chargeReminderHours), [2, nil, nil])
        XCTAssertEqual(options.map(\.detectedName), ["AJ179 V2 MAX", "RK84 5.0", "Pro (2.4GHz receiver)"])
    }

    // MARK: Notification text

    func testNoticeText() {
        func text(_ notice: BatteryState.Notice) -> [String] {
            let text = NoticeText(.init(deviceID: "x", name: "Desk Mouse", notice: notice), now: start + 7200)
            return [text.title, text.body]
        }
        XCTAssertEqual(text(.lowBattery(percent: 15)), ["Desk Mouse battery low: 15%", "Time to charge it."])
        XCTAssertEqual(text(.chargeReminder(since: start)),
                       ["Desk Mouse is probably fully charged", "It has been charging for 2 h 0 min."])
        XCTAssertEqual(text(.maybeFull), ["Desk Mouse may be fully charged", "It sent a new charging status."])
    }

    // MARK: The settings file

    func testSettingsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SettingsStore(folder: folder)
        XCTAssertEqual(store.load(), AppSettings())

        usb(.usb, cable)
        list.rename(mouse, to: "Desk Mouse")
        list.pin(mouse)
        list.setShowsText(false)
        try store.save(list.settings)
        XCTAssertEqual(store.load(), list.settings)

        try Data(#"{"devices": {"x": {"lowBatteryThreshold": 500, "chargeReminderHours": 0}}, "later": 1}"#.utf8)
            .write(to: store.file)
        let loaded = store.load()
        XCTAssertTrue(loaded.showsText)
        XCTAssertEqual(loaded.devices["x"]?.lowBatteryThreshold, 95)
        XCTAssertEqual(loaded.devices["x"]?.chargeReminderHours, 0.5)

        try Data("not json".utf8).write(to: store.file)
        XCTAssertEqual(store.load(), AppSettings())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file.path))
        let aside = folder.appendingPathComponent("settings-damaged.json")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "not json")
    }
}
