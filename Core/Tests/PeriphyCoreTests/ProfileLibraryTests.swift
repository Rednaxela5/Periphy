import XCTest
@testable import PeriphyCore

final class ProfileLibraryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("periphy-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The AJ179 profile as the user's own, under another ID.
    private func mine(_ id: String, pid: String = "0x5C2F") throws -> Profile {
        let file = Folders.profiles.appendingPathComponent("ajazz/ajazz-aj179-v2-max.json")
        let text = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: "\"ajazz-aj179-v2-max\"", with: "\"\(id)\"")
            .replacingOccurrences(of: "0x5C2F", with: pid)
            .replacingOccurrences(of: "0x5D2E", with: pid == "0x5C2F" ? "0x5D2E" : pid)
        return try ProfileLoader().load(data: Data(text.utf8), fileName: id + ".json")
    }

    func testBothKindsLoadWithoutAConflict() throws {
        let library = ProfileLibrary(bundled: [try aj179()], user: [try mine("other", pid: "0x0001")])
        XCTAssertEqual(library.conflicts, [])
        XCTAssertEqual(library.active(choices: [:]).map(\.id), ["ajazz-aj179-v2-max", "other"])
    }

    func testAConflictIsAskedOnce() throws {
        for id in ["ajazz-aj179-v2-max", "my-mouse"] {
            let library = ProfileLibrary(bundled: try loadAll(Folders.profiles), user: [try mine(id)])
            XCTAssertEqual(library.conflicts.map(\.officialIDs), [["ajazz-aj179-v2-max"]])
            XCTAssertEqual(library.undecided(choices: [:]).map(\.id), [id])
            XCTAssertEqual(library.active(choices: [:]).count, 3)
            XCTAssertEqual(library.undecided(choices: [id: .user]), [])

            let user = library.active(choices: [id: .user])
            XCTAssertEqual(user.map(\.id), ["gamesir-nova-2-lite", "gamesir-nova-lite", id])
            let builtIn = library.active(choices: [id: .bundled])
            XCTAssertEqual(builtIn.map(\.id), ["ajazz-aj179-v2-max", "gamesir-nova-2-lite", "gamesir-nova-lite"])
        }
    }

    func testOnlyOneUserProfilePerDevice() throws {
        let library = ProfileLibrary(bundled: [], user: [try mine("a"), try mine("b"), try mine("c", pid: "0x0001")])
        XCTAssertEqual(library.active(choices: [:]).map(\.id), ["a", "c"])
    }

    func testSavingAndLoading() throws {
        let store = UserProfileStore(folder: folder.appendingPathComponent("profiles"))
        XCTAssertEqual(try store.load().profiles, [])
        try store.save(JSONEncoder().encode(try mine("a")), id: "a")
        try store.save(Data("{".utf8), id: "broken")
        let result = try store.load()
        XCTAssertEqual(result.profiles, [try mine("a")])
        XCTAssertEqual(result.errors.map(\.file), ["broken.json"])
    }

    func testTheChoiceIsSaved() throws {
        let store = SettingsStore(folder: folder)
        var list = DeviceList(profiles: [])
        list.chooseProfile(.user, forLearned: "x")
        try store.save(list.settings)
        XCTAssertEqual(store.load().profileChoices, ["x": .user])
    }

    func testReloadingKeepsLevelsAndWarnings() throws {
        let keyboard = BluetoothReading(peripheralID: "K", name: "Keyboard", level: 10)
        var list = DeviceList(profiles: [try aj179()])
        _ = list.update("ajazz-aj179-v2-max") { $0.receive(bytes("c0 01 3d 00"), at: now) }
        XCTAssertEqual(list.bluetooth(keyboard, at: now).count, 1)

        var new = list.reloaded(profiles: [try aj179(), try mine("new", pid: "0x0001")]) { _ in nil }
        XCTAssertEqual(new.sessions.map(\.id), ["ajazz-aj179-v2-max", "new"])
        XCTAssertEqual(new.sessions[0].state.display.level, 61)
        XCTAssertEqual(new.bluetooth(keyboard, at: now), [], "warned already")
    }

    func testAProfileNotInUseIsNoDeviceInTheSettings() throws {
        var list = DeviceList(profiles: [try aj179(), try mine("gone", pid: "0x0001")])
        list.rename("gone", to: "Old name")
        list.rename("bluetooth-K", to: "Keyboard")
        XCTAssertEqual(list.reloaded(profiles: [try aj179()]) { _ in nil }.options().map(\.name), ["Keyboard"])
        // The name is still there when the profile comes back.
        XCTAssertEqual(list.reloaded(profiles: [try mine("gone", pid: "0x0001")]) { _ in nil }.settings.devices["gone"]?.customName,
                       "Old name")
        // A pinned one stays, so the choice in the settings is not blank.
        list.pin("gone")
        XCTAssertEqual(list.reloaded(profiles: []) { _ in nil }.options().map(\.id), ["bluetooth-K", "gone"])
    }

    func testChoicesInTheSettings() {
        XCTAssertTrue(AppSettings.thresholdChoices(including: 20).allSatisfy(AppSettings.thresholds.contains))
        XCTAssertTrue(AppSettings.reminderChoices(including: 2).allSatisfy(AppSettings.reminderHours.contains))
        XCTAssertEqual(AppSettings.thresholdChoices(including: 20).filter { $0 == 20 }.count, 1)
        XCTAssertEqual(AppSettings.thresholdChoices(including: 35).prefix(8), [5, 10, 15, 20, 25, 30, 35, 40])
        XCTAssertEqual(AppSettings.reminderChoices(including: 3.5).prefix(8), [0.5, 1, 1.5, 2, 2.5, 3, 3.5, 4])
    }

    func testTheLearnedNameIsShownOnTheDongle() throws {
        let dongle = USBDevice(key: "d", name: "Wireless-Receiver")
        func name(_ name: String, wired: String?) throws -> String? {
            var list = DeviceList(profiles: [try mine("x")])
            list.learned("x", name: name, wiredName: wired, bluetoothName: nil)
            _ = list.usb("x", .receiver, dongle, at: now)
            return list.visible(at: now).first?.status.name
        }
        XCTAssertEqual(try name("AJAZZ AJ179", wired: "AJAZZ AJ179"), "AJAZZ AJ179")
        XCTAssertEqual(try name("My Mouse", wired: "AJAZZ AJ179"), "My Mouse")
        XCTAssertEqual(try name("My Mouse", wired: nil), "My Mouse")
    }

    func testTextsNameTheKindOfDevice() {
        let text = StatusText(display: BatteryState().display, type: .keyboard, device: nil, donglePresent: true, now: now)
        XCTAssertEqual(text.name, "Keyboard (not connected)")
        XCTAssertEqual(text.connection, "Connection: waiting for the keyboard")
    }
}
