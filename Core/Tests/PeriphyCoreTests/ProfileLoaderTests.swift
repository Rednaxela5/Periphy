import XCTest
@testable import PeriphyCore

final class ProfileLoaderTests: XCTestCase {
    func testLoadsTheAJ179Profile() throws {
        let profile = try aj179()
        XCTAssertEqual(profile.type, .mouse)
        XCTAssertEqual(profile.access, .readOnly)
        XCTAssertEqual(profile.chargeReminderHours, 2)
        let receiver = try XCTUnwrap(profile.connections.receiver)
        XCTAssertEqual(receiver.match.vendorID, 0x249A)
        XCTAssertEqual(receiver.match.productID, 0x5C2F)
        XCTAssertEqual(receiver.match.usagePage, 1)
        XCTAssertEqual(receiver.match.usage, 0)
        XCTAssertEqual(receiver.quirks, [.chargingReportsFull, .ignoreFirstFullAfterUnplug, .offlineRepeatsLastValues])
        XCTAssertEqual(profile.connections.usb?.match.vendorID, 0x248A)
        XCTAssertEqual(profile.connections.usb?.match.productID, 0x5D2E)
        XCTAssertEqual(profile.connections.bluetooth?.match.nameContains, "AJ179")
    }

    func testLoadsTheControllerProfiles() throws {
        let profiles = try loadAll(Folders.profiles).filter { $0.type == .controller }
        XCTAssertEqual(profiles.map(\.id), ["gamesir-nova-2-lite", "gamesir-nova-lite"])
        for profile in profiles {
            let receiver = try XCTUnwrap(profile.connections.receiver)
            XCTAssertEqual(receiver.battery, .notReported)
            XCTAssertEqual(receiver.messages, [])
            XCTAssertNotNil(receiver.reason)
            // The app may open none of the dongle's interfaces.
            for usage in [HIDUsage(page: 1, usage: 4), .init(page: 1, usage: 5), .init(page: 0xFF7A, usage: 1)] {
                let interface = HIDInterface(vendorID: receiver.match.vendorID, productID: receiver.match.productID,
                                             primary: usage, all: [usage])
                XCTAssertFalse(HIDPolicy.mayOpen(interface, for: receiver.match))
            }
        }
        XCTAssertEqual(profiles[1].connections.receiver?.match.manufacturer, "Zikway")
        XCTAssertEqual(profiles[1].connections.bluetooth?.battery, .gameController)
    }

    func testEveryProfileSurvivesEncodingAndDecoding() throws {
        for profile in try loadAll(Folders.profiles) + loadAll(Folders.formats) {
            let data = try JSONEncoder().encode(profile)
            XCTAssertEqual(try ProfileLoader().load(data: data, fileName: profile.id + ".json"), profile)
        }
    }

    /// Each file has one deliberate mistake. The path shows it was rejected for that mistake.
    func testRejectsEveryInvalidProfileForTheRightReason() throws {
        let expected = [
            "bad-sample-bytes.json": "samples[0].bytes",
            "bad-vendor-id.json": "connections.receiver.match.vid",
            "charging-off-equals-on.json": "connections.receiver.messages[0].charging.off",
            "curve-too-short.json": "connections.receiver.messages[0].battery.curve",
            "empty-manufacturer.json": "connections.receiver.match.manufacturer",
            "falling-curve.json": "connections.receiver.messages[0].battery.curve",
            "future-version.json": "schema",
            "gamepad-interface.json": "connections.receiver.match",
            "keyboard-interface.json": "connections.receiver.match",
            "lookup-over-100.json": "connections.receiver.messages[0].battery.map",
            "media-key-interface.json": "connections.receiver.match",
            "missing-name.json": "name",
            "mouse-interface.json": "connections.receiver.match",
            "no-connections.json": "connections",
            "no-samples.json": "samples",
            "not-json.json": "",
            "not-reported-with-messages.json": "connections.receiver.messages",
            "not-reported-with-quirks.json": "connections.receiver.quirks",
            "not-reported-with-samples.json": "samples",
            "not-reported-with-usage.json": "connections.receiver.match",
            "not-reported-without-reason.json": "connections.receiver.reason",
            "null-value.json": "connections.receiver.match.product",
            "reason-with-messages.json": "connections.receiver.reason",
            "receiver-without-usage.json": "connections.receiver.match",
            "steps-zero-max.json": "connections.receiver.messages[0].battery.max",
            "unknown-bluetooth-battery.json": "connections.bluetooth.battery",
            "unknown-format.json": "connections.receiver.messages[0].battery.format",
            "unknown-key-nested.json": "connections.receiver.messages[0].battery.max",
            "unknown-key-top.json": "script",
            "unknown-quirk.json": "connections.receiver.quirks[3]",
            "unknown-receiver-battery.json": "connections.receiver.battery",
            "usb-mouse-interface.json": "connections.usb.match",
            "wrong-file-name.json": "id",
        ]
        let result = try ProfileLoader().load(folder: Folders.invalid)
        XCTAssertEqual(result.profiles.map(\.id), [])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: result.errors.map { ($0.file, $0.path) }), expected)
        XCTAssertTrue(result.errors.allSatisfy { !$0.reason.isEmpty })
    }

    func testABadFileDoesNotBlockTheOthers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for source in [Folders.profiles.appendingPathComponent("ajazz/ajazz-aj179-v2-max.json"),
                       Folders.invalid.appendingPathComponent("bad-vendor-id.json")] {
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
        }
        try Data("not a profile".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        let result = try ProfileLoader().load(folder: folder)
        XCTAssertEqual(result.profiles.map(\.id), ["ajazz-aj179-v2-max"])
        XCTAssertEqual(result.errors.map(\.description),
                       ["bad-vendor-id.json: connections.receiver.match.vid: must look like 0x249A"])
    }

    func testLoadsBrandFoldersButNotTheIndex() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let brand = folder.appendingPathComponent("ajazz")
        try FileManager.default.createDirectory(at: brand, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Folders.profiles.appendingPathComponent("ajazz/ajazz-aj179-v2-max.json"),
                                         to: brand.appendingPathComponent("ajazz-aj179-v2-max.json"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("index.json"))
        let result = try ProfileLoader().load(folder: folder)
        XCTAssertEqual(result.profiles.map(\.id), ["ajazz-aj179-v2-max"])
        XCTAssertEqual(result.errors, [])
    }

    func testSendsRequestsIsReportedAsUnsupported() throws {
        let file = Folders.profiles.appendingPathComponent("ajazz/ajazz-aj179-v2-max.json")
        let text = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "read-only", with: "sends-requests")
        XCTAssertThrowsError(try ProfileLoader().load(data: Data(text.utf8), fileName: file.lastPathComponent)) { error in
            XCTAssertEqual((error as? ProfileError)?.path, "access")
        }
    }

    func testMissingFolderThrows() {
        XCTAssertThrowsError(try ProfileLoader().load(folder: URL(fileURLWithPath: "/no/such/folder"))) { error in
            XCTAssertEqual((error as? ProfileError)?.file, "folder")
        }
    }
}
