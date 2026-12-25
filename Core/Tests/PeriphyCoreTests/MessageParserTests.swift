import XCTest
@testable import PeriphyCore

final class MessageParserTests: XCTestCase {
    func testEverySampleInEveryProfile() throws {
        try checkSamples(in: Folders.profiles)
    }

    /// Covers percent, voltage (both byte orders), steps and lookup at 0, 100, between and out of range.
    /// tools/check_profiles.py runs the same files.
    func testEveryBatteryFormat() throws {
        try checkSamples(in: Folders.formats)
    }

    private func checkSamples(in folder: URL) throws {
        for profile in try loadAll(folder) {
            for sample in profile.samples {
                let receiver = try XCTUnwrap(profile.connections.receiver)
                let event = MessageParser(connection: receiver).parse(sample.bytes)
                let label = "\(profile.id) \(sample.bytes)"
                let expect = sample.expect
                switch event {
                case .battery(let percent, let charging, let online):
                    if let level = expect.battery {
                        XCTAssertEqual(percent.map(Expectation.Level.percent) ?? .unavailable, level, label)
                    }
                    if let value = expect.charging { XCTAssertEqual(charging, value, label) }
                    if let value = expect.online { XCTAssertEqual(online, value, label) }
                    XCTAssertNil(expect.dpi, label)
                    XCTAssertNil(expect.stage, label)
                case .dpi(let dpi, let stage):
                    if let value = expect.dpi { XCTAssertEqual(dpi, value, label) }
                    if let value = expect.stage { XCTAssertEqual(stage, value, label) }
                    XCTAssertNil(expect.battery, label)
                    XCTAssertNil(expect.charging, label)
                    XCTAssertNil(expect.online, label)
                case .unknown, .unknownCharging:
                    XCTFail("\(label) was not recognized")
                }
            }
        }
    }

    func testAJ179EdgeCases() throws {
        let parser = MessageParser(connection: try XCTUnwrap(aj179().connections.receiver))
        XCTAssertEqual(parser.parse(bytes("c0 01 00 00")), .battery(percent: 0, charging: false, online: true))
        XCTAssertEqual(parser.parse(bytes("c0 01 65 00")), .battery(percent: nil, charging: false, online: true))
        XCTAssertEqual(parser.parse(bytes("c0 01 4b")), .unknown, "charging byte missing")
        XCTAssertEqual(parser.parse(bytes("c0 01 4b 02")), .unknownCharging(online: true))
        XCTAssertEqual(parser.parse(bytes("c0 00 4b ff")), .unknownCharging(online: false))
        XCTAssertEqual(parser.parse(bytes("c0")), .unknown)
        XCTAssertEqual(parser.parse(bytes("c2 26")), .unknown, "DPI byte missing")
        XCTAssertEqual(parser.parse(bytes("c1 01 4b 00")), .unknown)
        XCTAssertEqual(parser.parse([]), .unknown)
        let padded = bytes("c0 01 4b 00") + [UInt8](repeating: 0, count: 28)
        XCTAssertEqual(parser.parse(padded), .battery(percent: 75, charging: false, online: true), "full 32-byte report")
    }

    func testShortMessagesInEveryFormat() throws {
        for profile in try loadAll(Folders.formats) {
            let parser = MessageParser(connection: try XCTUnwrap(profile.connections.receiver))
            XCTAssertEqual(parser.parse([0xB0]), .unknown, profile.id)
            if profile.id.contains("voltage") {
                XCTAssertEqual(parser.parse([0xB0, 0x0D]), .unknown, "\(profile.id): one voltage byte")
            }
        }
    }

    func testFirstFittingRuleWinsAndAllConditionsMustFit() throws {
        let connection = try decode(ReceiverConnection.self, """
        {"match": {"vid": "0x1234", "pid": "0x0001", "usagePage": 65280, "usage": 1}, "messages": [
          {"kind": "battery", "when": {"0": "0x01", "1": "0x02"}, "battery": {"format": "percent", "byte": 2}},
          {"kind": "dpi", "when": {"0": "0x01"}, "dpi": {"byte": 2, "multiply": 100}}
        ]}
        """)
        let parser = MessageParser(connection: connection)
        XCTAssertEqual(parser.parse([1, 2, 30]), .battery(percent: 30, charging: false, online: true))
        XCTAssertEqual(parser.parse([1, 3, 30]), .dpi(dpi: 3000, stage: nil))
        XCTAssertEqual(parser.parse([2, 2, 30]), .unknown)
    }
}
