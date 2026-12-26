import Foundation

/// What the user was doing when a message arrived.
public enum LearnStep: Int, Comparable, Sendable {
    /// Switching to 2.4GHz.
    case connect
    case move
    /// Waiting for the receiver to notice that the device is off. The AJ179 dongle takes about a minute.
    case turnOff
    case turnOn
    case plugIn
    case unplug

    public static let prompts: [LearnStep] = [.move, .turnOff, .turnOn, .plugIn, .unplug]

    public static func < (a: LearnStep, b: LearnStep) -> Bool { a.rawValue < b.rawValue }
}

/// A message from one of the receiver's vendor interfaces.
public struct LearnMessage: Equatable, Sendable {
    public let step: LearnStep
    public let interface: HIDUsage
    /// Whether the first byte is only the number of the report.
    public let usesReportIDs: Bool
    public let bytes: [UInt8]
    public let date: Date

    public init(step: LearnStep, interface: HIDUsage, usesReportIDs: Bool = false, bytes: [UInt8],
                date: Date = .distantPast) {
        self.step = step
        self.interface = interface
        self.usesReportIDs = usesReportIDs
        self.bytes = bytes
        self.date = date
    }
}

/// The true level, to compare the messages with.
public struct LearnReference: Equatable, Sendable {
    public enum Source: Sendable { case bluetooth, user }

    public let level: Int
    public let source: Source

    public init(level: Int, source: Source) {
        self.level = level
        self.source = source
    }

    var text: String { source == .bluetooth ? "Bluetooth said \(level)%" : "you said \(level)%" }
}

/// Works out which byte of a receiver's messages holds the battery level.
///
/// The user acts by hand, so a message can still show the old state at the start of a step. That is
/// why it looks for the change within a step instead of one value for the whole step.
public struct LearnAnalysis: Equatable, Sendable {
    public enum Confidence: Int, Comparable, Sendable {
        /// Fits, but so could chance. Never used for a profile.
        case weak
        case likely
        case strong

        public static func < (a: Confidence, b: Confidence) -> Bool { a.rawValue < b.rawValue }
    }

    /// Messages of one kind: the same interface and the same first byte.
    public struct Group: Hashable, Sendable {
        public let interface: HIDUsage
        /// The first byte. On an interface that numbers its reports also the second one, if that fits better.
        public let header: [UInt8]
    }

    public struct Battery: Equatable, Sendable {
        public let group: Group
        public let format: BatteryFormat
        public let confidence: Confidence
        /// The last level that was not read while charging.
        public let level: Int
        public let explanation: String

        /// Such as "byte 2, percent".
        public var place: String {
            switch format {
            case .percent(let byte): return "byte \(byte), percent"
            case .voltage(let low, let high, _): return "bytes \(min(low, high)) and \(max(low, high)), voltage"
            case .steps(let byte, let max): return "byte \(byte), \(max) steps"
            case .lookup(let byte, _): return "byte \(byte), codes"
            }
        }
    }

    /// A byte that is 1 or 0.
    public struct Flag: Equatable, Sendable {
        public let group: Group
        public let byte: Int
        public let confidence: Confidence
        public let explanation: String
    }

    public let messageCount: Int
    /// How many messages of each kind arrived, in order of their first byte.
    public let groups: [(group: Group, count: Int)]
    /// Every candidate, the best one first.
    public let batteries: [Battery]
    /// In the same messages as the best battery candidate. Without one, the best of all.
    public let charging: Flag?
    /// Charging was seen, but in other messages than the level. A profile cannot describe that.
    public let chargingIsElsewhere: Bool
    /// 1 while the device is on the wireless link.
    public let online: Flag?
    public let quirks: Set<Quirk>
    /// What the quirks mean, in plain words. Only what was really seen.
    public let remarks: [String]
    /// Real messages for the profile, with what they should give.
    let examples: [Example]

    struct Example: Equatable, Sendable {
        let bytes: [UInt8]
        let level: Int?
        let charging: Bool?
        let online: Bool?
        let note: String?
    }

    /// The candidate to use, if one is good enough.
    public var battery: Battery? { batteries.first.flatMap { $0.confidence > .weak ? $0 : nil } }

    public static func == (a: LearnAnalysis, b: LearnAnalysis) -> Bool {
        a.messageCount == b.messageCount && a.batteries == b.batteries && a.charging == b.charging
            && a.online == b.online && a.quirks == b.quirks && a.examples == b.examples
    }

    public init(messages: [LearnMessage], reference: LearnReference?) {
        let kinds = Self.kinds(of: messages.filter { !$0.bytes.isEmpty })
        messageCount = messages.count
        groups = kinds.filter { $0.group.header.count == 1 }.map { ($0.group, $0.messages.count) }

        batteries = kinds.flatMap { $0.batteries(reference) }.sorted { a, b in
            func isShorter(_ a: Ranked, _ b: Ranked) -> Bool { a.battery.group.header.count < b.battery.group.header.count }
            if a.score != b.score { return a.score.lexicographicallyPrecedes(b.score, by: >) }
            return isShorter(a, b)
        }.map(\.battery)

        let best = batteries.first.flatMap { $0.confidence > .weak ? $0 : nil }
        let anyCharging = kinds.compactMap(\.charging).max { $0.confidence < $1.confidence }
        guard let best, let kind = kinds.first(where: { $0.group == best.group }) else {
            charging = anyCharging
            chargingIsElsewhere = false
            online = kinds.compactMap(\.online).first
            quirks = []
            remarks = []
            examples = []
            return
        }
        charging = kind.charging
        chargingIsElsewhere = kind.charging == nil && anyCharging != nil
        online = kind.online
        (quirks, remarks) = kind.quirks(best)
        examples = kind.examples(best)
    }

    /// Whether the receiver has reported that the device was turned off, so there is no need to wait longer.
    public static func hasSeenOff(_ messages: [LearnMessage]) -> Bool {
        // Enough to see a change, also if the receiver sends all the time.
        kinds(of: Array(messages.filter { !$0.bytes.isEmpty && $0.step <= .turnOff }.suffix(2000))).contains { kind in
            guard let online = kind.online else { return false }
            return kind.messages.contains { $0.step == .turnOff && $0.bytes[online.byte] == 0 }
        }
    }

    private static func kinds(of messages: [LearnMessage]) -> [Kind] {
        var order: [Group] = []
        var found: [Group: [LearnMessage]] = [:]
        func add(_ message: LearnMessage, headerLength: Int) {
            guard message.bytes.count > headerLength else { return }
            let group = Group(interface: message.interface, header: Array(message.bytes.prefix(headerLength)))
            if found[group] == nil { order.append(group) }
            found[group, default: []].append(message)
        }
        for message in messages {
            add(message, headerLength: 1)
            // The report number may be the same for every kind of message, so try the next byte as well.
            if message.usesReportIDs { add(message, headerLength: 2) }
        }
        return order.map { Kind(group: $0, messages: found[$0]!) }
            .sorted { $0.group.header.lexicographicallyPrecedes($1.group.header) }
    }
}

// MARK: - One kind of message

private struct Ranked {
    let battery: LearnAnalysis.Battery
    /// Compared from the first number to the last. Higher is better.
    let score: [Int]
}

private struct Kind {
    let group: LearnAnalysis.Group
    /// In the order they arrived.
    let messages: [LearnMessage]
    let charging: LearnAnalysis.Flag?
    let online: LearnAnalysis.Flag?
    /// Positions every message has, after the header. Profiles allow 0 to 63.
    private let positions: Range<Int>

    init(group: LearnAnalysis.Group, messages: [LearnMessage]) {
        self.group = group
        self.messages = messages
        let start = group.header.count
        let positions = start..<max(start, min(messages.map(\.bytes.count).min() ?? 0, 64))
        self.positions = positions

        let flags = positions.filter { byte in messages.allSatisfy { $0.bytes[byte] <= 1 } }
        let charging = flags.compactMap { Self.charging(byte: $0, group, messages) }
            .max { ($0.confidence.rawValue, -$0.byte) < ($1.confidence.rawValue, -$1.byte) }
        self.charging = charging
        online = flags.filter { $0 != charging?.byte }.compactMap { Self.online(byte: $0, group, messages) }.first
    }

    /// 0 before the charger is plugged in, then 1, then 0 again once it is unplugged.
    private static func charging(byte: Int, _ group: LearnAnalysis.Group, _ messages: [LearnMessage]) -> LearnAnalysis.Flag? {
        func values(_ fits: (LearnStep) -> Bool) -> [UInt8] {
            messages.filter { fits($0.step) }.map { $0.bytes[byte] }
        }
        let before = values { $0 < .plugIn }, during = values { $0 == .plugIn }, after = values { $0 == .unplug }
        guard before.allSatisfy({ $0 == 0 }), during.last == 1, changesOnce(during), changesOnce(after.map { 1 - $0 }),
              (before + during + after).contains(0) else { return nil }
        let wentBack = after.last == 0
        return .init(group: group, byte: byte, confidence: wentBack ? .strong : .likely,
                     explanation: "Byte \(byte) was 1 while plugged in and 0 "
                        + (wentBack ? "otherwise." : "before. It was not seen going back to 0."))
    }

    /// 1 on the wireless link. 0 while the device was off, or not yet switched to 2.4GHz.
    private static func online(byte: Int, _ group: LearnAnalysis.Group, _ messages: [LearnMessage]) -> LearnAnalysis.Flag? {
        let moving = messages.filter { $0.step <= .move }.map { $0.bytes[byte] }
        let switching = messages.filter { $0.step == .turnOff || $0.step == .turnOn }.map { $0.bytes[byte] }
        guard switching.contains(0) || (moving.first == 0 && moving.last == 1), changesOnce(moving),
              messages.contains(where: { $0.bytes[byte] == 1 }) else { return nil }
        return .init(group: group, byte: byte, confidence: .strong,
                     explanation: "Byte \(byte) was 0 while it was off or not connected.")
    }

    /// Any number of zeros, then any number of ones.
    private static func changesOnce(_ values: [UInt8]) -> Bool {
        zip(values, values.dropFirst()).allSatisfy { $0 <= $1 }
    }

    private func isCharging(_ message: LearnMessage) -> Bool? { charging.map { message.bytes[$0.byte] == 1 } }
    private func isOnline(_ message: LearnMessage) -> Bool { online.map { message.bytes[$0.byte] == 1 } ?? true }

    /// Messages with the real level: before charging, and with the device awake if there are such.
    /// After unplugging, the level can be a leftover, so only the last message there counts.
    private var resting: [LearnMessage] {
        var found = messages.filter { $0.step < .plugIn || ($0.step == .plugIn && isCharging($0) == false) }
        if found.isEmpty { found = messages.filter { $0.step == .unplug && isCharging($0) != true }.suffix(1) }
        let awake = found.filter(isOnline)
        return awake.isEmpty ? found : awake
    }

    // MARK: Battery

    func batteries(_ reference: LearnReference?) -> [Ranked] {
        let resting = resting
        guard !resting.isEmpty else { return [] }
        let free = positions.filter { $0 != charging?.byte && $0 != online?.byte }
        let steps = Set(resting.map(\.step)).count

        func candidate(_ format: BatteryFormat, _ confidence: LearnAnalysis.Confidence, kind: Int, fit: Int,
                       _ explanation: String) -> Ranked? {
            guard let level = format.percent(in: resting.last!.bytes) else { return nil }
            return Ranked(
                battery: .init(group: group, format: format, confidence: confidence, level: level, explanation: explanation),
                score: [confidence.rawValue, kind, charging?.confidence.rawValue ?? -1, fit, steps, -(format.positions.min() ?? 0)])
        }

        func percent(_ byte: Int) -> Ranked? {
            let values = resting.map { Int($0.bytes[byte]) }
            guard values.allSatisfy({ $0 <= 100 }), values.contains(where: { $0 > 0 }) else { return nil }
            let seen = Self.range(values)
            guard let reference else {
                guard values.min()! >= 5, values.max()! - values.min()! <= 5 else { return nil }
                return candidate(.percent(byte: byte), charging == nil ? .weak : .likely, kind: 3, fit: 0,
                                 "Byte \(byte) was \(seen), which could be a percentage.")
            }
            // A real receiver now and then sends one level that is off, so half of them is enough.
            let close = values.filter { $0 > 0 && abs($0 - reference.level) <= 2 }.count
            guard close * 2 >= values.count else { return nil }
            let isSure = charging != nil || (close >= 2 && steps >= 2)
            return candidate(.percent(byte: byte), isSure ? .strong : .likely, kind: 3, fit: 100 * close / values.count,
                             "Byte \(byte) was \(seen), and \(reference.text).")
        }

        func voltage(_ first: Int, little: Bool) -> Ranked? {
            let low = little ? first : first + 1, high = little ? first + 1 : first
            let values = resting.map { Int($0.bytes[high]) << 8 | Int($0.bytes[low]) }
            guard values.allSatisfy({ (3000...4300).contains($0) }) else { return nil }
            let format = BatteryFormat.voltage(low: low, high: high, curve: BatteryFormat.typicalCurve)
            let distance = reference.map { abs($0.level - (format.percent(in: resting.last!.bytes) ?? 0)) }
            // The curve is general, so the level may be well off. Without a level, charging must back it up.
            let isLikely = distance.map { $0 <= 30 } ?? (charging != nil)
            return candidate(format, isLikely ? .likely : .weak, kind: 2, fit: 100 - (distance ?? 100),
                             "Bytes \(first) and \(first + 1) were \(Self.range(values)) as one number, which looks like "
                                + "millivolts. The percentage is an estimate.")
        }

        func bars(_ byte: Int) -> (max: Int, value: Int)? {
            let values = Set(resting.map { Int($0.bytes[byte]) })
            guard let reference, values.count == 1, let value = values.first, value > 0 else { return nil }
            // 4 bars, meaning level / 25, are the most common.
            let max = [4, 5, 3, 10, 8].first { value <= $0 && abs(value * 100 - reference.level * $0) < 100 }
            return max.map { ($0, value) }
        }

        let barBytes = free.compactMap { byte in bars(byte).map { (byte, $0) } }
        // Small numbers are everywhere, so one alone is only a guess, and several are no answer.
        let barConfidence: LearnAnalysis.Confidence = barBytes.count == 1 && charging != nil ? .likely : .weak
        return free.compactMap(percent)
            + free.filter { free.contains($0 + 1) }.flatMap { [voltage($0, little: true), voltage($0, little: false)] }.compactMap { $0 }
            + barBytes.compactMap { byte, bars in
                candidate(.steps(byte: byte, max: bars.max), barConfidence, kind: 1, fit: 0,
                          "Byte \(byte) was \(bars.value), which could mean \(bars.value) of \(bars.max) bars.")
            }
    }

    private static func range(_ values: [Int]) -> String {
        let low = values.min()!, high = values.max()!
        return low == high ? "\(low)" : "\(low) to \(high)"
    }

    // MARK: Quirks and samples

    func quirks(_ battery: LearnAnalysis.Battery) -> (Set<Quirk>, [String]) {
        var quirks: Set<Quirk> = []
        var remarks: [String] = []
        func level(_ message: LearnMessage) -> Int? { battery.format.percent(in: message.bytes) }

        let whileCharging = messages.filter { isCharging($0) == true }.map(level)
        // At a real level close to 100% nothing can be told.
        if battery.level < 95, !whileCharging.isEmpty, whileCharging.allSatisfy({ $0 == 100 }) {
            // The leftover does not come every time, and ignoring it costs only one reading.
            quirks.formUnion([.chargingReportsFull, .ignoreFirstFullAfterUnplug])
            remarks.append("It always says 100% while charging, so no level is shown then.")
            if let end = messages.lastIndex(where: { isCharging($0) == true }),
               let next = messages[(end + 1)...].first(where: isOnline), level(next) == 100 {
                remarks.append("It still said 100% once after unplugging. That one is ignored.")
            }
        }
        if online != nil {
            quirks.insert(.offlineRepeatsLastValues)
            remarks.append("It says when it is off or asleep. The level in those messages is ignored.")
        }
        return (quirks, remarks)
    }

    /// A few different messages for every state that was seen.
    func examples(_ battery: LearnAnalysis.Battery) -> [LearnAnalysis.Example] {
        let resting = resting
        let last = resting.last?.bytes
        var chosen: [(message: LearnMessage, note: String?)] = []
        func add(_ message: LearnMessage?, _ note: String? = nil) {
            guard let message, !chosen.contains(where: { $0.message.bytes == message.bytes }) else { return }
            chosen.append((message, note))
        }
        add(resting.last)
        add(resting.first { $0.bytes != last })
        let fakes = self.quirks(battery).0.contains(.chargingReportsFull)
        add(messages.last { isCharging($0) == true }, fakes ? "Charging. The 100% is fake." : "Charging.")
        if let end = messages.lastIndex(where: { isCharging($0) == true }) {
            let next = messages[(end + 1)...].first(where: isOnline)
            let isLeftover = fakes && next.flatMap { battery.format.percent(in: $0.bytes) } == 100
            add(next, isLeftover ? "Leftover 100% right after unplugging." : nil)
        }
        add(messages.first { !isOnline($0) }, "Off or asleep, last values repeated.")
        return chosen.map { message, note in
            .init(bytes: Array(message.bytes.prefix(64)), level: battery.format.percent(in: message.bytes),
                  charging: isCharging(message), online: online == nil ? nil : isOnline(message), note: note)
        }
    }
}

extension BatteryFormat {
    /// A rough curve for a lithium battery, used until someone measures the device.
    static let typicalCurve: [CurvePoint] = [
        .init(millivolts: 3300, percent: 0), .init(millivolts: 3700, percent: 50), .init(millivolts: 4150, percent: 100),
    ]
}
