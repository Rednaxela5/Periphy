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
            "curve-too-short.json": "connections.receiver.messages[0].battery.curve",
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
            "null-value.json": "connections.receiver.match.product",
            "receiver-without-usage.json": "connections.receiver.match",
            "steps-zero-max.json": "connections.receiver.messages[0].battery.max",
            "unknown-format.json": "connections.receiver.messages[0].battery.format",
            "unknown-key-nested.json": "connections.receiver.messages[0].battery.max",
            "unknown-key-top.json": "script",
            "unknown-quirk.json": "connections.receiver.quirks[3]",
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
        for source in [Folders.profiles.appendingPathComponent("ajazz-aj179-v2-max.json"),
                       Folders.invalid.appendingPathComponent("bad-vendor-id.json")] {
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
        }
        try Data("not a profile".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        let result = try ProfileLoader().load(folder: folder)
        XCTAssertEqual(result.profiles.map(\.id), ["ajazz-aj179-v2-max"])
        XCTAssertEqual(result.errors.map(\.description),
                       ["bad-vendor-id.json: connections.receiver.match.vid: must look like 0x249A"])
    }

    func testSendsRequestsIsReportedAsUnsupported() throws {
        let file = Folders.profiles.appendingPathComponent("ajazz-aj179-v2-max.json")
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
