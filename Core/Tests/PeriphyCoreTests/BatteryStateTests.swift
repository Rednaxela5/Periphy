import XCTest
@testable import PeriphyCore

final class BatteryStateTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private var parser: MessageParser!
    private var state: BatteryState!

    override func setUpWithError() throws {
        let profile = try aj179()
        parser = MessageParser(connection: try XCTUnwrap(profile.connections.receiver))
        state = BatteryState(profile: profile)
    }

    @discardableResult
    private func send(_ text: String, after seconds: TimeInterval = 0) -> [BatteryState.Notice] {
        state.apply(.message(parser.parse(bytes(text))), at: start + seconds)
    }

    @discardableResult
    private func apply(_ input: BatteryState.Input, after seconds: TimeInterval = 0) -> [BatteryState.Notice] {
        state.apply(input, at: start + seconds)
    }

    private func expect(_ level: Int?, charging: Bool = false, _ connection: BatteryState.Connection,
                        _ note: String = "", line: UInt = #line) {
        XCTAssertEqual(state.display.level, level, "level \(note)", line: line)
        XCTAssertEqual(state.display.charging, charging, "charging \(note)", line: line)
        XCTAssertEqual(state.display.connection, connection, "connection \(note)", line: line)
    }

    func testReplayOfTheRealLog() {
        expect(nil, .none)
        apply(.wiredPresent(true))
        expect(nil, charging: true, .wired)
        apply(.wiredPresent(false))
        expect(nil, .none)

        send("c0 01 64 00"); expect(nil, .wireless, "just after unplugging")
        send("c0 00 64 00"); expect(nil, .wirelessAsleep)
        send("c0 01 4b 00"); expect(75, .wireless)
        send("c0 01 4a 00"); expect(74, .wireless)
        send("c0 00 4a 00"); expect(74, .wirelessAsleep, "last level kept")
        send("c0 01 64 01"); expect(nil, charging: true, .wireless)
        send("c0 00 64 01"); expect(nil, charging: true, .wirelessAsleep, "still charging")
    }

    // MARK: Unknown charging flag

    func testAnUnknownChargingFlagIsAnnouncedOncePerCharge() {
        send("c0 01 64 01")
        XCTAssertEqual(send("c0 01 64 02", after: 60), [.maybeFull])
        expect(nil, charging: true, .wireless, "nothing else changes")
        XCTAssertEqual(state.display.updatedAt, start + 60)
        XCTAssertEqual(send("c0 01 64 03", after: 61), [])
        XCTAssertEqual(apply(.tick, after: 3 * 3600), [], "both full messages share one limit")
        send("c0 01 50 00", after: 3 * 3600)
        send("c0 01 64 01", after: 4 * 3600)
        XCTAssertEqual(apply(.tick, after: 6 * 3600), [.chargeReminder(since: start + 4 * 3600)])
        XCTAssertEqual(send("c0 01 64 02", after: 6 * 3600), [])
    }

    func testAnUnknownFlagKeepsTheLevelAndIsIgnoredWhileAsleep() {
        send("c0 01 4b 00")
        XCTAssertEqual(send("c0 00 64 02", after: 60), [])
        expect(75, .wirelessAsleep)
        XCTAssertEqual(state.display.updatedAt, start)
        XCTAssertEqual(send("c0 01 64 02", after: 60), [.maybeFull])
        expect(75, .wireless)
    }

    // MARK: Changed choices

    func testANewThresholdAppliesAtTheNextReading() {
        apply(.bluetoothLevel(60))
        state.lowBatteryThreshold = 70
        XCTAssertEqual(apply(.bluetoothLevel(60)), [.lowBattery(percent: 60)])
        XCTAssertEqual(apply(.bluetoothLevel(60)), [])
        state.lowBatteryThreshold = 50
        XCTAssertEqual(apply(.bluetoothLevel(60)), [])
        state.lowBatteryThreshold = 70
        XCTAssertEqual(apply(.bluetoothLevel(60)), [.lowBattery(percent: 60)], "it was above in between")
    }

    func testReminderHoursCanChangeWhileCharging() {
        send("c0 01 64 01")
        state.chargeReminderHours = 0.5
        XCTAssertEqual(apply(.tick, after: 1799), [])
        XCTAssertEqual(apply(.tick, after: 1800), [.chargeReminder(since: start)])
    }

    // MARK: Leftover 100%

    func testLeftoverFullIsIgnoredOnlyOnce() {
        send("c0 01 64 01")
        send("c0 01 64 00"); expect(nil, .wireless)
        send("c0 01 64 00"); expect(100, .wireless, "a second 100% is real")
    }

    func testARealReadingEndsTheWait() {
        send("c0 01 64 01")
        send("c0 01 50 00"); expect(80, .wireless)
        send("c0 01 64 00"); expect(100, .wireless)
    }

    func testFullIsShownWhenItNeverCharged() {
        send("c0 01 64 00"); expect(100, .wireless)
    }

    // MARK: Charging and wired mode

    func testOldLevelIsClearedWhenChargingStarts() {
        send("c0 01 4b 00")
        apply(.wiredPresent(true)); expect(nil, charging: true, .wired)
        apply(.wiredPresent(false)); expect(nil, .wireless, "75% must not come back")
    }

    func testRepeatedWiredPresenceChangesNothing() {
        send("c0 01 4b 00")
        apply(.wiredPresent(false)); expect(75, .wireless, "it was not wired before")
    }

    func testOfflineMessagesOnlyChangeTheConnection() {
        send("c0 01 4b 00")
        let before = state.saved
        XCTAssertEqual(send("c0 00 05 01", after: 60), [])
        expect(75, .wirelessAsleep)
        XCTAssertEqual(state.saved, before)
    }

    func testOutOfRangeLevelOnlyChangesTheConnection() {
        send("c0 01 4b 00")
        send("c0 00 4b 00")
        send("c0 01 ff 01", after: 60)
        expect(75, .wireless)
        XCTAssertEqual(state.display.updatedAt, start)
    }

    func testRemovingTheReceiverKeepsTheLevel() {
        send("c0 01 4b 00")
        apply(.receiverPresent(true)); expect(75, .wireless)
        apply(.receiverPresent(false)); expect(75, .none)
    }

    func testWithoutQuirksLevelsAreTakenAsTheyCome() {
        state = BatteryState()
        send("c0 01 28 01"); expect(40, charging: true, .wireless)
        send("c0 01 64 00"); expect(100, .wireless)
        send("c0 00 32 00"); expect(50, .wirelessAsleep)
    }

    // MARK: Time and DPI

    func testUpdateTime() {
        XCTAssertNil(state.display.updatedAt)
        send("c0 01 4b 00", after: 10)
        XCTAssertEqual(state.display.updatedAt, start + 10)
        send("c0 00 4b 00", after: 20)
        send("c2 26 18", after: 30)
        XCTAssertEqual(state.display.updatedAt, start + 10, "asleep and DPI messages are not readings")
        apply(.bluetoothLevel(70), after: 40)
        apply(.bluetoothLevel(70), after: 50)
        XCTAssertEqual(state.display.updatedAt, start + 50, "an unchanged Bluetooth level is still live")
    }

    func testDPI() {
        send("c0 01 4b 00")
        send("c2 26 18")
        XCTAssertEqual(state.display.dpi, 1200)
        XCTAssertEqual(state.display.stage, 3)
        expect(75, .wireless)
    }

    // MARK: Bluetooth

    func testBluetooth() {
        send("c0 01 64 01")
        apply(.bluetoothLevel(60)); expect(60, .bluetooth, "charging came from the receiver")
        apply(.bluetoothLevel(101)); expect(60, .bluetooth)
        apply(.bluetoothLevel(nil)); expect(60, .wireless)
    }

    func testWiredWinsOverBluetooth() {
        apply(.bluetoothLevel(60))
        apply(.wiredPresent(true)); expect(nil, charging: true, .wired)
        apply(.wiredPresent(false)); expect(60, .bluetooth)
    }

    func testBluetoothEndsTheWaitForARealReading() {
        send("c0 01 64 01")
        send("c0 01 64 00"); expect(nil, .wireless)
        apply(.bluetoothLevel(100)); expect(100, .bluetooth)
        apply(.bluetoothLevel(nil)); expect(100, .wireless)
    }

    // MARK: Notifications

    func testLowBatteryWarnsOnceUntilAboveTheThreshold() {
        XCTAssertEqual(send("c0 01 15 00"), [], "21%")
        XCTAssertEqual(send("c0 01 14 00"), [.lowBattery(percent: 20)])
        XCTAssertEqual(send("c0 01 13 00"), [])
        XCTAssertEqual(send("c0 01 64 01"), [], "charging alone does not reset it")
        XCTAssertEqual(send("c0 01 12 00"), [])
        XCTAssertEqual(send("c0 01 15 00"), [])
        XCTAssertEqual(send("c0 01 05 00"), [.lowBattery(percent: 5)])
        XCTAssertEqual(apply(.bluetoothLevel(4)), [], "one warning across connections")
    }

    func testLowBatteryOverBluetooth() {
        XCTAssertEqual(apply(.bluetoothLevel(20)), [.lowBattery(percent: 20)])
        XCTAssertEqual(apply(.bluetoothLevel(20)), [])
    }

    func testChargeReminderFiresOncePerCharge() {
        XCTAssertEqual(apply(.tick, after: 99_999), [], "not charging")
        send("c0 01 64 01")
        send("c0 01 64 01", after: 3600)
        XCTAssertEqual(apply(.tick, after: 7199), [])
        XCTAssertEqual(apply(.tick, after: 7200), [.chargeReminder(since: start)], "repeats do not restart the time")
        XCTAssertEqual(apply(.tick, after: 9000), [])
        apply(.wiredPresent(true), after: 9100)
        XCTAssertEqual(apply(.tick, after: 99_000), [], "same charge, now on the cable")
        apply(.wiredPresent(false), after: 100_000)
        XCTAssertEqual(apply(.tick, after: 200_000), [])
        apply(.wiredPresent(true), after: 200_000)
        XCTAssertEqual(apply(.tick, after: 207_200), [.chargeReminder(since: start + 200_000)])
    }

    // MARK: Saved state

    func testSavedStateSurvivesARestart() throws {
        send("c2 26 18")
        send("c0 01 0a 00")
        send("c0 01 64 01", after: 100)
        let saved = try JSONDecoder().decode(BatteryState.Saved.self, from: JSONEncoder().encode(state.saved))
        XCTAssertEqual(saved, state.saved)
        state = BatteryState(profile: try aj179(), saved: saved)
        expect(nil, charging: true, .none)
        XCTAssertEqual(state.display.dpi, 1200)
        XCTAssertEqual(apply(.tick, after: 7300), [.chargeReminder(since: start + 100)])
        send("c0 01 64 00"); expect(nil, .wireless, "the leftover 100% is still ignored")
        XCTAssertEqual(send("c0 01 09 00"), [], "already warned before the restart")
    }
}
