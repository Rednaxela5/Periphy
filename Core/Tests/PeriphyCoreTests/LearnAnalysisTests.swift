import XCTest
@testable import PeriphyCore

final class LearnAnalysisTests: XCTestCase {
    private static let vendor = HIDUsage(page: 1, usage: 0)

    private func session(_ steps: [(LearnStep, [String])], reportIDs: Bool = false) -> [LearnMessage] {
        steps.flatMap { step, texts in
            texts.map { .init(step: step, interface: Self.vendor, usesReportIDs: reportIDs, bytes: bytes($0)) }
        }
    }

    /// AJ179 messages as in PROJECT_FACTS.md and in the order of the report log, padded to 32 bytes like
    /// the real ones. The charging ones are the samples from PROJECT_FACTS.md.
    private func aj179Session() -> [LearnMessage] {
        session([
            (.connect, ["c0 00 3c 00", "c0 01 3d 00", "c0 01 3c 00"]),
            (.move, ["c2 26 18 00 00 00 01", "c2 36 20 00 00 00 01", "c2 06 08 00 00 00 01"]),
            (.turnOff, ["c0 00 3c 00"]), (.turnOn, ["c0 01 3b 00"]),
            // The first message still comes from before the charger was plugged in.
            (.plugIn, ["c0 01 3b 00", "c0 01 64 01"]),
            (.unplug, ["c0 01 64 01", "c0 01 64 00", "c0 01 3d 00"]),
        ]).map { .init(step: $0.step, interface: $0.interface, bytes: $0.bytes + Array(repeating: 0, count: 32 - $0.bytes.count)) }
    }

    private func analyze(_ steps: [(LearnStep, [String])], level: Int? = nil, reportIDs: Bool = false) -> LearnAnalysis {
        LearnAnalysis(messages: session(steps, reportIDs: reportIDs),
                      reference: level.map { .init(level: $0, source: .user) })
    }

    // MARK: AJ179

    func testFindsEverythingInTheAJ179Session() throws {
        let result = LearnAnalysis(messages: aj179Session(), reference: .init(level: 61, source: .bluetooth))
        let battery = try XCTUnwrap(result.battery)
        XCTAssertEqual(battery.format, .percent(byte: 2))
        XCTAssertEqual(battery.group.header, [0xC0])
        XCTAssertEqual(battery.confidence, .strong)
        XCTAssertEqual(battery.level, 59)
        XCTAssertEqual(battery.place, "byte 2, percent")
        XCTAssertEqual(battery.explanation, "Byte 2 was 59 to 61, and Bluetooth said 61%.")
        XCTAssertEqual(result.charging?.byte, 3)
        XCTAssertEqual(result.charging?.confidence, .strong)
        XCTAssertEqual(result.online?.byte, 1)
        XCTAssertEqual(result.quirks, [.chargingReportsFull, .ignoreFirstFullAfterUnplug, .offlineRepeatsLastValues])
        XCTAssertEqual(result.remarks.count, 3)
        XCTAssertEqual(result.groups.map(\.group.header), [[0xC0], [0xC2]])
        XCTAssertEqual(result.groups.map(\.count), [10, 3])
    }

    func testFindsTheAJ179BytesAtEveryLevel() {
        for level in 3...94 {
            let hex = String(format: "%02x", level)
            let result = analyze([
                (.connect, ["c0 00 \(hex) 00 00 00", "c0 01 \(hex) 00 00 00"]), (.move, ["c2 26 18 00 00 00"]),
                (.turnOn, ["c0 00 \(hex) 00 00 00", "c0 01 \(hex) 00 00 00"]),
                (.plugIn, ["c0 01 64 01 00 00"]), (.unplug, ["c0 01 64 00 00 00"]),
            ], level: level)
            XCTAssertEqual(result.battery?.format, .percent(byte: 2), "at \(level)%")
            XCTAssertEqual(result.battery?.level, level)
            XCTAssertEqual(result.charging?.byte, 3)
            XCTAssertEqual(result.online?.byte, 1)
            XCTAssertTrue(result.quirks.contains(.chargingReportsFull), "at \(level)%")
        }
    }

    func testAJ179WithoutKnowingTheLevelIsOnlyLikely() {
        let result = LearnAnalysis(messages: aj179Session(), reference: nil)
        XCTAssertEqual(result.battery?.format, .percent(byte: 2))
        XCTAssertEqual(result.battery?.confidence, .likely)
        XCTAssertEqual(result.charging?.byte, 3)
        XCTAssertEqual(result.online?.byte, 1)
    }

    /// The log has 52% between two readings of 59%.
    func testOneLevelThatIsOffDoesNotMatter() {
        let result = analyze([(.connect, ["c0 01 3b 00", "c0 01 34 00"]), (.turnOn, ["c0 01 3b 00"])], level: 59)
        XCTAssertEqual(result.battery?.format, .percent(byte: 2))
    }

    /// Plugged into the Mac, the mouse leaves the wireless link and never reports charging.
    func testAJ179ChargedFromTheMac() {
        let result = analyze([(.connect, ["c0 01 3b 00"]), (.turnOn, ["c0 00 3b 00", "c0 01 3b 00"]),
                              (.plugIn, ["c0 00 3b 00"]), (.unplug, ["c0 01 3b 00"])], level: 59)
        XCTAssertEqual(result.battery?.format, .percent(byte: 2))
        XCTAssertNil(result.charging)
        XCTAssertEqual(result.online?.byte, 1)
        XCTAssertEqual(result.quirks, [.offlineRepeatsLastValues])
    }

    func testOnlineIsFoundWhenSwitchingTo24GHz() {
        let result = analyze([(.connect, ["c0 00 3b 00", "c0 01 3b 00"]), (.turnOn, ["c0 01 3b 00"])], level: 59)
        XCTAssertEqual(result.online?.byte, 1)
        // A byte that is always 1, or falls while the device is in use, is something else.
        XCTAssertNil(analyze([(.connect, ["c0 01 3b 00"]), (.turnOn, ["c0 01 3b 00"])], level: 59).online)
        XCTAssertNil(analyze([(.connect, ["c0 01 3b"]), (.move, ["c0 00 3b"]), (.turnOn, ["c0 00 3b"])], level: 59).online)
    }

    /// The first real run of the tutorial, on 26 December 2026. The mouse was off for only a few seconds.
    func testTheRealSessionWithoutASleepSignal() throws {
        let result = analyze([(.connect, ["c0 01 4b 00"]), (.turnOn, ["c0 01 4b 00"]), (.plugIn, ["c0 01 64 01"]),
                              (.unplug, ["c0 01 64 00", "c0 01 4a 00"])], level: 75)
        XCTAssertEqual(result.battery?.format, .percent(byte: 2))
        XCTAssertEqual(result.battery?.confidence, .strong)
        XCTAssertEqual(result.charging?.byte, 3)
        XCTAssertNil(result.online)
        XCTAssertEqual(result.quirks, [.chargingReportsFull, .ignoreFirstFullAfterUnplug])
    }

    func testNoticesWhenTheReceiverReportsOff() {
        func seen(_ steps: [(LearnStep, [String])]) -> Bool { LearnAnalysis.hasSeenOff(session(steps)) }
        XCTAssertTrue(seen([(.connect, ["c0 01 4b 00"]), (.turnOff, ["c0 00 4b 00"])]))
        XCTAssertTrue(seen([(.turnOff, ["c0 01 4b 00", "c0 00 4b 00"])]))
        XCTAssertFalse(seen([]))
        // Still awake, or a zero from before.
        XCTAssertFalse(seen([(.connect, ["c0 01 4b 00"]), (.turnOff, ["c0 01 4b 00"])]))
        XCTAssertFalse(seen([(.connect, ["c0 00 4b 00", "c0 01 4b 00"]), (.turnOff, ["c2 26 18 00"])]))
    }

    // MARK: Other formats

    func testVoltageInBothByteOrders() throws {
        // 3700 mV is 0x0E74, 3900 mV is 0x0F3C.
        for (rest, plugged, low, high) in [("05 74 0e 00", "05 3c 0f 01", 1, 2), ("05 0e 74 00", "05 0f 3c 01", 2, 1)] {
            let result = analyze([(.connect, [rest]), (.turnOn, [rest]), (.plugIn, [plugged]), (.unplug, [rest])], level: 55)
            let battery = try XCTUnwrap(result.battery)
            XCTAssertEqual(battery.format, .voltage(low: low, high: high, curve: BatteryFormat.typicalCurve))
            XCTAssertEqual(battery.confidence, .likely)
            XCTAssertEqual(battery.level, 50)
            XCTAssertEqual(battery.place, "bytes 1 and 2, voltage")
            XCTAssertEqual(result.charging?.byte, 3)
            XCTAssertEqual(result.quirks, [])
        }
    }

    func testVoltageFarFromTheLevelIsNotUsed() {
        let result = analyze([(.connect, ["05 ff 0f 00"]), (.plugIn, ["05 ff 0f 01"]), (.unplug, ["05 ff 0f 00"])], level: 10)
        XCTAssertNil(result.battery)
        XCTAssertEqual(result.batteries.first?.confidence, .weak)
    }

    func testBars() {
        let steps: [(LearnStep, [String])] = [
            (.connect, ["07 03 00"]), (.turnOn, ["07 03 00"]), (.plugIn, ["07 03 01"]), (.unplug, ["07 03 00"]),
        ]
        let result = analyze(steps, level: 70)
        XCTAssertEqual(result.battery?.format, .steps(byte: 1, max: 4))
        XCTAssertEqual(result.battery?.level, 75)
        XCTAssertNil(analyze(steps).battery, "without a level, a small number says nothing")
        XCTAssertNil(analyze([(.connect, ["07 03 00"]), (.move, ["07 03 00"])], level: 70).battery, "no charging to back it up")
    }

    func testPercentWinsOverVoltageAndBars() {
        // Byte 1 is 60%, bytes 2 and 3 are 3700 mV, byte 4 is 2 of 4 bars.
        let result = analyze([(.connect, ["05 3c 74 0e 02 00"]), (.plugIn, ["05 3c 74 0e 02 01"]),
                              (.unplug, ["05 3c 74 0e 02 00"])], level: 60)
        XCTAssertEqual(result.battery?.format, .percent(byte: 1))
        XCTAssertEqual(result.quirks, [], "60% while charging is a real level")
        XCTAssertTrue(result.batteries.contains { $0.place == "bytes 2 and 3, voltage" })
        XCTAssertTrue(result.batteries.contains { $0.place == "byte 4, 4 steps" })
    }

    func testNumberedReports() throws {
        // Every message starts with report number 3. The second byte is the kind.
        let result = analyze([
            (.connect, ["03 a1 48 00"]), (.move, ["03 b2 05 07", "03 b2 09 02"]), (.turnOn, ["03 a1 48 00"]),
            (.plugIn, ["03 a1 64 01"]), (.unplug, ["03 a1 48 00"]),
        ], level: 72, reportIDs: true)
        let battery = try XCTUnwrap(result.battery)
        XCTAssertEqual(battery.format, .percent(byte: 2))
        XCTAssertEqual(battery.group.header, [0x03, 0xA1])
        XCTAssertEqual(result.charging?.byte, 3)
        XCTAssertEqual(result.groups.map(\.count), [6], "groups are shown by their first byte")

        // The level right after the report number.
        let short = analyze([(.connect, ["03 48 00"]), (.turnOn, ["03 47 00"]), (.plugIn, ["03 48 01"]),
                             (.unplug, ["03 48 00"])], level: 72, reportIDs: true)
        XCTAssertEqual(short.battery?.format, .percent(byte: 1))
        XCTAssertEqual(short.battery?.group.header, [0x03])
    }

    // MARK: Look-alikes and missing things

    func testLookAlikesAreNotTakenForTheLevel() throws {
        // The DPI message once holds 0x3c = 60 too, but the real one is backed up by charging.
        let result = analyze([(.connect, ["c0 01 3c 00"]), (.move, ["c2 46 3c 00"]), (.turnOn, ["c0 00 3c 00", "c0 01 3c 00"]),
                              (.plugIn, ["c0 01 64 01"]), (.unplug, ["c0 01 3c 00"])], level: 60)
        XCTAssertEqual(result.battery?.group.header, [0xC0])
        // A constant 1 is no charging flag, and zeros are no level.
        let constant = analyze([(.connect, ["c0 01 00 00"]), (.plugIn, ["c0 01 00 00"]), (.unplug, ["c0 01 00 00"])], level: 1)
        XCTAssertNil(constant.charging)
        XCTAssertNil(analyze([(.connect, ["c0 00 00"])], level: 2).battery)
    }

    func testChargingNeedsTheRightMoments() {
        func charging(_ before: String, _ during: [String], _ after: [String]) -> LearnAnalysis.Flag? {
            analyze([(.connect, ["c0 32 \(before)"]), (.plugIn, during.map { "c0 32 \($0)" }),
                     (.unplug, after.map { "c0 32 \($0)" })], level: 50).charging
        }
        XCTAssertEqual(charging("00", ["01"], ["00"])?.confidence, .strong)
        XCTAssertEqual(charging("00", ["00", "01"], ["01", "00"])?.confidence, .strong)
        XCTAssertEqual(charging("00", ["01"], [])?.confidence, .likely)
        XCTAssertEqual(charging("00", ["01"], ["01"])?.confidence, .likely)
        XCTAssertNil(charging("01", ["01"], ["00"]))
        XCTAssertNil(charging("00", ["01", "00"], ["00"]))
        XCTAssertNil(charging("00", ["00"], ["01"]))
        XCTAssertNil(charging("00", ["02"], ["00"]), "only 1 counts")
    }

    func testChargingInOtherMessagesIsReported() {
        let result = analyze([(.connect, ["c0 32", "c1 00"]), (.turnOn, ["c0 32"]), (.plugIn, ["c1 01"]), (.unplug, ["c1 00"])],
                             level: 50)
        XCTAssertEqual(result.battery?.format, .percent(byte: 1))
        XCTAssertNil(result.charging)
        XCTAssertTrue(result.chargingIsElsewhere)
    }

    func testARealFullBatteryProvesNoQuirk() {
        let result = analyze([(.connect, ["c0 01 64 00"]), (.turnOn, ["c0 00 64 00", "c0 01 64 00"]),
                              (.plugIn, ["c0 01 64 01"]), (.unplug, ["c0 01 64 00"])], level: 100)
        XCTAssertEqual(result.battery?.format, .percent(byte: 2))
        XCTAssertEqual(result.quirks, [.offlineRepeatsLastValues])
    }

    func testNoMessagesAndUselessMessages() {
        let nothing = LearnAnalysis(messages: [], reference: .init(level: 50, source: .user))
        XCTAssertEqual(nothing.messageCount, 0)
        XCTAssertNil(nothing.battery)
        let useless = analyze([(.move, ["c2 26 18", "c2", "", "c2 36 20"])], level: 80)
        XCTAssertEqual(useless.messageCount, 4)
        XCTAssertNil(useless.battery)
        XCTAssertEqual(useless.quirks, [])
    }

    func testMessagesOfDifferentLengths() {
        let result = analyze([(.connect, ["c0 32 00", "c0 32 00 07"]), (.plugIn, ["c0 32 01"]), (.unplug, ["c0 32 00"])], level: 50)
        XCTAssertEqual(result.battery?.format, .percent(byte: 1))
        XCTAssertEqual(result.charging?.byte, 2)
    }

    // MARK: The profile

    private let receiver = UnknownReceiver(id: "r", vendorID: 0x249A, productID: 0x5C2F, product: "Wireless-Receiver",
                                           suggestedType: .mouse)

    private func learned(_ name: String = "AJAZZ AJ179 V2 MAX") -> LearnedProfile {
        LearnedProfile(name: name, brand: "AJAZZ", type: .mouse, receiver: receiver,
                       cable: .init(vendorID: 0x248A, productID: 0x5D2E, product: "AJAZZ AJ179 V2 MAX"),
                       bluetoothName: "AJ179 V2 MAX",
                       analysis: LearnAnalysis(messages: aj179Session(), reference: .init(level: 61, source: .bluetooth)))
    }

    func testTheLearnedProfileWorksLikeTheBuiltInOne() throws {
        let (profile, data) = try learned().make()
        let builtIn = try aj179()
        XCTAssertEqual(profile.id, builtIn.id)
        XCTAssertEqual(profile.status, .unverified)
        XCTAssertEqual(profile.connections.usb, builtIn.connections.usb)
        XCTAssertEqual(profile.connections.receiver?.match, builtIn.connections.receiver?.match)
        XCTAssertEqual(profile.connections.receiver?.messages.first, builtIn.connections.receiver?.messages.first)
        XCTAssertEqual(profile.connections.receiver?.quirks, builtIn.connections.receiver?.quirks)
        XCTAssertEqual(profile.connections.bluetooth?.match.nameContains, "AJ179 V2 MAX")
        XCTAssertEqual(profile.samples.count, 5)
        XCTAssertTrue(profile.samples.allSatisfy { sample in aj179Session().contains { $0.bytes == sample.bytes } })
        XCTAssertEqual(try ProfileLoader().load(data: data, fileName: "ajazz-aj179-v2-max.json"), profile)
        // Every built-in battery sample means the same to both.
        let mine = MessageParser(connection: try XCTUnwrap(profile.connections.receiver))
        let theirs = MessageParser(connection: try XCTUnwrap(builtIn.connections.receiver))
        for sample in builtIn.samples where sample.bytes[0] == 0xC0 {
            XCTAssertEqual(mine.parse(sample.bytes), theirs.parse(sample.bytes))
        }
    }

    func testEveryFormatMakesAValidProfile() throws {
        let sessions: [([(LearnStep, [String])], Int)] = [
            ([(.connect, ["05 74 0e 00"]), (.plugIn, ["05 3c 0f 01"]), (.unplug, ["05 74 0e 00"])], 55),
            ([(.connect, ["05 0e 74 00"]), (.plugIn, ["05 0f 3c 01"]), (.unplug, ["05 0e 74 00"])], 55),
            ([(.connect, ["07 03 00"]), (.plugIn, ["07 03 01"]), (.unplug, ["07 03 00"])], 70),
            ([(.connect, ["07 46"])], 70),
        ]
        for (steps, level) in sessions {
            var draft = learned("Test")
            draft.analysis = analyze(steps, level: level)
            draft.cable = nil
            draft.bluetoothName = nil
            draft.type = .other
            let profile = try draft.make().profile
            XCTAssertEqual(profile.type, .other)
            XCTAssertNil(profile.connections.usb)
            XCTAssertNil(profile.connections.bluetooth)
            guard case .battery(let rule)? = profile.connections.receiver?.messages.first else { return XCTFail("no rule") }
            XCTAssertEqual(rule.battery, draft.analysis.battery?.format)
        }
    }

    func testIDsAndUnusableNames() throws {
        XCTAssertEqual(learned("Größe  X-7 (Pro)").id, "große-x-7-pro".replacingOccurrences(of: "ß", with: "ss"))
        XCTAssertEqual(learned("Sam's Mouse").id, "sams-mouse")
        XCTAssertEqual(learned("无线鼠标").id, "device-249a-5c2f")
        XCTAssertEqual(learned(" Razer™ Été 2 ").id, "razer-ete-2")
        XCTAssertThrowsError(try learned("  ").make())
        var draft = learned()
        draft.bluetoothName = "M1"
        XCTAssertNil(try draft.make().profile.connections.bluetooth, "too short to match by")
        draft.analysis = LearnAnalysis(messages: [], reference: nil)
        XCTAssertThrowsError(try draft.make())
    }

    func testTheScreensAdaptToTheModes() {
        func flow(_ cable: Bool, _ bluetooth: Bool, _ level: Bool = false, type: DeviceType = .mouse) -> [LearnScreen] {
            LearnScreen.flow(type: type, hasCable: cable, hasBluetooth: bluetooth, asksLevel: level)
        }
        let rest: [LearnScreen] = [.receiver, .prompt(.move), .prompt(.turnOff), .prompt(.turnOn), .prompt(.plugIn), .prompt(.unplug), .result, .saved]
        XCTAssertEqual(flow(true, true), [.device, .cable, .bluetooth] + rest)
        XCTAssertEqual(flow(false, true), [.device, .bluetooth] + rest)
        XCTAssertEqual(flow(true, false), [.device, .cable, .level] + rest)
        XCTAssertEqual(flow(false, true, true), [.device, .bluetooth, .level] + rest)
        XCTAssertEqual(flow(true, true, type: .controller), [.device, .controller])
    }
}
