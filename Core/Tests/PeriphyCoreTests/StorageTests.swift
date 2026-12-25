import XCTest
@testable import PeriphyCore

final class StorageTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)  // 1970-01-12 13:46:40 UTC
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("periphy-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Report log

    func testLogLines() throws {
        let log = ReportLog(folder: folder, timeZone: try XCTUnwrap(TimeZone(identifier: "UTC")))
        try log.append(source: "dongle", bytes: bytes("c0 01 4f 00"), at: start)
        try log.append(source: "dongle", bytes: bytes("c2 26 18"), at: start + 1)
        XCTAssertEqual(try String(contentsOf: log.file, encoding: .utf8),
                       "1970-01-12 13:46:40  dongle  c0 01 4f 00\n1970-01-12 13:46:41  dongle  c2 26 18\n")
    }

    func testLogRotatesAndKeepsOneOldFile() throws {
        // Each line is 32 bytes, so three fit in 100.
        let log = ReportLog(folder: folder, maxBytes: 100, timeZone: try XCTUnwrap(TimeZone(identifier: "UTC")))
        for value in 0..<7 { try log.append(source: "dongle", bytes: [UInt8(value)], at: start) }
        func values(_ file: URL) throws -> [String] {
            try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { String($0.suffix(2)) }
        }
        XCTAssertEqual(try values(log.oldFile), ["03", "04", "05"])
        XCTAssertEqual(try values(log.file), ["06"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    // MARK: Saved state

    func testTheLastLevelSurvivesARestart() throws {
        let profile = try aj179()
        let store = StateStore(folder: folder)
        XCTAssertNil(store.load(profileID: profile.id))

        var session = DeviceSession(profile: profile)
        _ = session.receive(bytes("c2 26 18"), at: start)
        _ = session.receive(bytes("c0 01 4f 00"), at: start)
        try store.save(session.state.saved, profileID: profile.id)

        let saved = try XCTUnwrap(store.load(profileID: profile.id))
        XCTAssertEqual(saved, session.state.saved)
        let status = DeviceSession(profile: profile, saved: saved).status(at: start + 3600)
        XCTAssertEqual(status.title, "79%")
        XCTAssertEqual(status.updated, "Updated: 1 h ago")
        XCTAssertEqual(status.dpi, "DPI: 1200 (stage 3)")
        XCTAssertEqual(status.name, "Mouse (not connected)")
    }

    func testDamagedStateIsIgnored() throws {
        let store = StateStore(folder: folder)
        try store.save(.init(), profileID: "x")
        let file = folder.appendingPathComponent("state-x.json")
        let good = try String(contentsOf: file, encoding: .utf8)
        try Data("{".utf8).write(to: file)
        XCTAssertNil(store.load(profileID: "x"))
        try Data(good.replacingOccurrences(of: "{", with: "{\"level\": 250,").utf8).write(to: file)
        XCTAssertNil(store.load(profileID: "x"))
    }

    // MARK: Cable changes while the app is closed

    private func restarted(chargingBy input: BatteryState.Input) throws -> BatteryState {
        var state = BatteryState(profile: try aj179())
        _ = state.apply(input, at: start)
        return BatteryState(profile: try aj179(), saved: state.saved)
    }

    func testCableStillThereKeepsTheChargingTime() throws {
        var state = try restarted(chargingBy: .wiredPresent(true))
        _ = state.apply(.wiredPresent(true), at: start + 500)
        XCTAssertTrue(state.display.charging)
        XCTAssertEqual(state.display.chargingSince, start)
    }

    func testCableRemovedWhileClosedEndsCharging() throws {
        var state = try restarted(chargingBy: .wiredPresent(true))
        _ = state.apply(.wiredPresent(false), at: start + 500)
        XCTAssertFalse(state.display.charging)
        XCTAssertNil(state.display.level)
        // The leftover 100% is still ignored.
        _ = state.apply(.message(.battery(percent: 100, charging: false, online: true)), at: start + 501)
        XCTAssertNil(state.display.level)
    }

    func testNoCableAtLaunchDoesNotEndChargingFromAWallCharger() throws {
        var state = try restarted(chargingBy: .message(.battery(percent: 100, charging: true, online: true)))
        _ = state.apply(.wiredPresent(false), at: start + 500)
        XCTAssertTrue(state.display.charging)
        XCTAssertEqual(state.display.chargingSince, start)
    }
}
