/// One supported device, as stored in `profiles/<id>.json`.
/// The format is described by `schema/profile.schema.json`; decoding applies the same rules.
public struct Profile: Codable, Equatable, Sendable, Identifiable {
    public static let supportedSchema = 1

    public let schema: Int
    public let id: String
    public let name: String
    public let brand: String
    public let type: DeviceType
    public let status: ProfileStatus
    public let access: Access
    public let connections: Connections
    public let chargeReminderHours: Double?
    public let samples: [Sample]

    enum CodingKeys: String, CodingKey, CaseIterable {
        case schema, id, name, brand, type, status, access, connections, chargeReminderHours, samples
    }

    public init(from decoder: Decoder) throws {
        // The version comes first: a newer format may well have keys we do not know.
        let version = try decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .schema)
        try decoder.check(version == Self.supportedSchema,
                          "format version \(version) is not supported", at: CodingKeys.schema)
        let c = try decoder.strictContainer(CodingKeys.self)
        schema = version
        id = try c.decode(String.self, forKey: .id)
        try decoder.check(Self.isValidID(id), "must be lowercase words joined by hyphens", at: CodingKeys.id)
        name = try c.decode(String.self, forKey: .name)
        try decoder.check(!name.isEmpty, "must not be empty", at: CodingKeys.name)
        brand = try c.decode(String.self, forKey: .brand)
        try decoder.check(!brand.isEmpty, "must not be empty", at: CodingKeys.brand)
        type = try c.decode(DeviceType.self, forKey: .type)
        status = try c.decode(ProfileStatus.self, forKey: .status)
        access = try c.decode(Access.self, forKey: .access)
        connections = try c.decode(Connections.self, forKey: .connections)
        chargeReminderHours = try c.decodeIfPresent(Double.self, forKey: .chargeReminderHours)
        if let hours = chargeReminderHours {
            try decoder.check(hours > 0 && hours <= 24, "must be above 0 and at most 24",
                              at: CodingKeys.chargeReminderHours)
        }
        samples = try c.decodeIfPresent([Sample].self, forKey: .samples) ?? []
        let sendsMessages = connections.receiver.map { !$0.messages.isEmpty } ?? false
        try decoder.check(!sendsMessages || !samples.isEmpty,
                          "a receiver that sends messages needs at least one sample", at: CodingKeys.samples)
        try decoder.check(sendsMessages || samples.isEmpty,
                          "the profile has no receiver that sends messages", at: CodingKeys.samples)
    }

    private static func isValidID(_ id: String) -> Bool {
        id.split(separator: "-", omittingEmptySubsequences: false).allSatisfy { word in
            !word.isEmpty && word.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
        }
    }
}

public enum DeviceType: String, Codable, Sendable {
    case mouse, keyboard, headset, controller, other
}

public enum ProfileStatus: String, Codable, Sendable {
    case maintainerTested = "maintainer-tested"
    case communityTested = "community-tested"
    case untested
    /// Made by the "Learn this device" tutorial. Nobody has checked it.
    case unverified
}

public enum Access: String, Codable, Sendable {
    case readOnly = "read-only"
    /// Valid in the format, but not supported by the app in version 1.
    case sendsRequests = "sends-requests"
}

// MARK: - Connections

public enum ConnectionKind: String, Codable, Sendable {
    case receiver, usb, bluetooth
}

public struct Connections: Codable, Equatable, Sendable {
    public let receiver: ReceiverConnection?
    public let usb: USBConnection?
    public let bluetooth: BluetoothConnection?

    enum CodingKeys: String, CodingKey, CaseIterable { case receiver, usb, bluetooth }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        receiver = try c.decodeIfPresent(ReceiverConnection.self, forKey: .receiver)
        usb = try c.decodeIfPresent(USBConnection.self, forKey: .usb)
        bluetooth = try c.decodeIfPresent(BluetoothConnection.self, forKey: .bluetooth)
        try decoder.check(!c.allKeys.isEmpty, "needs at least one of receiver, usb, bluetooth")
    }
}

/// A 2.4GHz dongle. It sends battery messages on a vendor interface, or never passes the level on.
public struct ReceiverConnection: Codable, Equatable, Sendable {
    public enum Battery: String, Codable, Sendable { case notReported = "not-reported" }

    public let match: HIDMatch
    /// Empty if the battery is not reported.
    public let messages: [MessageRule]
    public let quirks: Set<Quirk>
    /// Nil for a dongle that sends messages.
    public let battery: Battery?
    /// Why there is no level, for the menu. Set only if the battery is not reported.
    public let reason: String?

    enum CodingKeys: String, CodingKey, CaseIterable { case match, messages, quirks, battery, reason }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        match = try c.decode(HIDMatch.self, forKey: .match)
        battery = try c.decodeIfPresent(Battery.self, forKey: .battery)
        if battery == .notReported {
            // Without a usage, `HIDPolicy.mayOpen` never allows opening it.
            try decoder.check(match.usagePage == nil, "a receiver that reports nothing is not opened, so it has no usage",
                              at: CodingKeys.match)
            for key in [CodingKeys.messages, .quirks] {
                try decoder.check(!c.contains(key), "is not allowed for this kind of receiver", at: key)
            }
            messages = []
            quirks = []
            reason = try c.decode(String.self, forKey: .reason)
            try decoder.check(reason?.isEmpty == false, "must not be empty", at: CodingKeys.reason)
            return
        }
        try decoder.check(!c.contains(.reason), "is not allowed for this kind of receiver", at: CodingKeys.reason)
        reason = nil
        try decoder.check(match.usagePage != nil, "a receiver needs usagePage and usage", at: CodingKeys.match)
        messages = try c.decode([MessageRule].self, forKey: .messages)
        try decoder.check(!messages.isEmpty, "needs at least one message", at: CodingKeys.messages)
        let list = try c.decodeIfPresent([Quirk].self, forKey: .quirks) ?? []
        quirks = Set(list)
        try decoder.check(quirks.count == list.count, "lists a quirk twice", at: CodingKeys.quirks)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(match, forKey: .match)
        if let battery {
            try c.encode(battery, forKey: .battery)
            try c.encodeIfPresent(reason, forKey: .reason)
            return
        }
        try c.encode(messages, forKey: .messages)
        try c.encode(quirks.sorted { $0.rawValue < $1.rawValue }, forKey: .quirks)
    }
}

public enum Quirk: String, Codable, Sendable {
    /// While charging, the level is a fixed 100% and must not be shown.
    case chargingReportsFull
    /// The first report after charging can still say 100%.
    case ignoreFirstFullAfterUnplug
    /// Offline messages repeat old values, so only their connection state counts.
    case offlineRepeatsLastValues
}

/// The device itself on a USB cable. Only its presence is used.
public struct USBConnection: Codable, Equatable, Sendable {
    public enum Presence: String, Codable, Sendable { case charging }

    public let match: HIDMatch
    public let whenPresent: Presence

    enum CodingKeys: String, CodingKey, CaseIterable { case match, whenPresent }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        match = try c.decode(HIDMatch.self, forKey: .match)
        whenPresent = try c.decode(Presence.self, forKey: .whenPresent)
    }
}

public struct BluetoothConnection: Codable, Equatable, Sendable {
    public enum Battery: String, Codable, Sendable {
        /// Battery service 0x180F, level characteristic 0x2A19.
        case standard
        /// Apple's GameController framework.
        case gameController = "gamecontroller"
    }

    public let match: BluetoothMatch
    public let battery: Battery

    enum CodingKeys: String, CodingKey, CaseIterable { case match, battery }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        match = try c.decode(BluetoothMatch.self, forKey: .match)
        battery = try c.decode(Battery.self, forKey: .battery)
    }
}

public struct BluetoothMatch: Codable, Equatable, Sendable {
    public let nameContains: String

    enum CodingKeys: String, CodingKey, CaseIterable { case nameContains }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        nameContains = try c.decode(String.self, forKey: .nameContains)
        try decoder.check(nameContains.unicodeScalars.count >= 3, "needs at least 3 characters",
                          at: CodingKeys.nameContains)
    }
}

public struct HIDMatch: Codable, Equatable, Sendable {
    public let vendorID: Int
    public let productID: Int
    public let product: String?
    /// If set, the device must report the same one.
    public let manufacturer: String?
    public let usagePage: Int?
    public let usage: Int?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case vendorID = "vid", productID = "pid", product, manufacturer, usagePage, usage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        func hexID(_ key: CodingKeys) throws -> Int {
            guard let value = parseHex(try c.decode(String.self, forKey: key), digits: 4) else {
                throw decoder.invalid("must look like 0x249A", at: key)
            }
            return value
        }
        func usageNumber(_ key: CodingKeys) throws -> Int? {
            let value = try c.decodeIfPresent(Int.self, forKey: key)
            try decoder.check(value.map((0...0xFFFF).contains) ?? true, "must be 0 to 65535", at: key)
            return value
        }
        vendorID = try hexID(.vendorID)
        productID = try hexID(.productID)
        product = try c.decodeIfPresent(String.self, forKey: .product)
        try decoder.check(product?.isEmpty != true, "must not be empty", at: CodingKeys.product)
        manufacturer = try c.decodeIfPresent(String.self, forKey: .manufacturer)
        try decoder.check(manufacturer?.isEmpty != true, "must not be empty", at: CodingKeys.manufacturer)
        usagePage = try usageNumber(.usagePage)
        usage = try usageNumber(.usage)
        try decoder.check((usagePage == nil) == (usage == nil), "usagePage and usage belong together")
        if let usagePage, let usage {
            try decoder.check(!HIDPolicy.carriesInput(usagePage: usagePage, usage: usage),
                              "usage \(usagePage)/\(usage) carries keystrokes or movement and must not be opened")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatHex(vendorID, digits: 4), forKey: .vendorID)
        try c.encode(formatHex(productID, digits: 4), forKey: .productID)
        try c.encodeIfPresent(product, forKey: .product)
        try c.encodeIfPresent(manufacturer, forKey: .manufacturer)
        try c.encodeIfPresent(usagePage, forKey: .usagePage)
        try c.encodeIfPresent(usage, forKey: .usage)
    }
}

public struct HIDUsage: Hashable, Sendable {
    public let page: Int
    public let usage: Int

    public init(page: Int, usage: Int) {
        self.page = page
        self.usage = usage
    }
}

/// One HID interface as macOS lists it, known without opening it.
public struct HIDInterface: Equatable, Sendable {
    public let vendorID: Int
    public let productID: Int
    public let primary: HIDUsage
    /// Every usage the interface declares, the primary one included.
    public let all: [HIDUsage]

    public init(vendorID: Int, productID: Int, primary: HIDUsage, all: [HIDUsage]) {
        self.vendorID = vendorID
        self.productID = productID
        self.primary = primary
        self.all = all
    }
}

/// HID interfaces Periphy must never open, whatever a profile says.
public enum HIDPolicy {
    public static func carriesInput(usagePage: Int, usage: Int) -> Bool {
        switch usagePage {
        case 1: return [1, 2, 4, 5, 6, 7].contains(usage)  // pointer, mouse, joystick, gamepad, keyboard, keypad
        case 7, 12: return true                            // key codes, media keys
        default: return false
        }
    }

    /// Whether the app may open an interface, checked before opening it. It must be exactly the
    /// one the profile names, and none of its usages may carry input. Anything unclear means no.
    public static func mayOpen(_ interface: HIDInterface, for match: HIDMatch) -> Bool {
        guard let usagePage = match.usagePage, let usage = match.usage else { return false }
        return interface.vendorID == match.vendorID
            && interface.productID == match.productID
            && interface.primary == HIDUsage(page: usagePage, usage: usage)
            && !interface.all.isEmpty
            && !([interface.primary] + interface.all).contains { carriesInput(usagePage: $0.page, usage: $0.usage) }
    }

    /// Whether the tutorial may open an interface no profile names. Stricter than `mayOpen`: every
    /// usage must be vendor-specific, so an interface that also has keys, movement or media keys is out.
    public static func mayLearn(_ interface: HIDInterface) -> Bool {
        !interface.all.isEmpty && ([interface.primary] + interface.all).allSatisfy {
            (0xFF00...0xFFFF).contains($0.page) || $0 == HIDUsage(page: 1, usage: 0)
        }
    }
}

// MARK: - Messages

public enum MessageRule: Codable, Equatable, Sendable {
    case battery(BatteryRule)
    case dpi(DPIRule)

    enum Kind: String, Codable { case battery, dpi }
    private enum KindKey: String, CodingKey { case kind }

    public init(from decoder: Decoder) throws {
        switch try decoder.container(keyedBy: KindKey.self).decode(Kind.self, forKey: .kind) {
        case .battery: self = .battery(try BatteryRule(from: decoder))
        case .dpi: self = .dpi(try DPIRule(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .battery(let rule): try rule.encode(to: encoder)
        case .dpi(let rule): try rule.encode(to: encoder)
        }
    }

    public var when: ByteConditions {
        switch self {
        case .battery(let rule): return rule.when
        case .dpi(let rule): return rule.when
        }
    }
}

public struct BatteryRule: Codable, Equatable, Sendable {
    let kind: MessageRule.Kind
    public let when: ByteConditions
    public let online: FlagField?
    public let battery: BatteryFormat
    public let charging: ChargingField?

    enum CodingKeys: String, CodingKey, CaseIterable { case kind, when, online, battery, charging }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        kind = .battery
        when = try c.decode(ByteConditions.self, forKey: .when)
        online = try c.decodeIfPresent(FlagField.self, forKey: .online)
        battery = try c.decode(BatteryFormat.self, forKey: .battery)
        charging = try c.decodeIfPresent(ChargingField.self, forKey: .charging)
    }
}

public struct DPIRule: Codable, Equatable, Sendable {
    let kind: MessageRule.Kind
    public let when: ByteConditions
    public let dpi: NumberField
    public let stage: NumberField?

    enum CodingKeys: String, CodingKey, CaseIterable { case kind, when, dpi, stage }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        kind = .dpi
        when = try c.decode(ByteConditions.self, forKey: .when)
        dpi = try c.decode(NumberField.self, forKey: .dpi)
        stage = try c.decodeIfPresent(NumberField.self, forKey: .stage)
    }
}

/// Byte positions and the values they must have, for example `{ "0": "0xC0" }`.
public struct ByteConditions: Codable, Equatable, Sendable {
    public let values: [Int: UInt8]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        var values: [Int: UInt8] = [:]
        for key in c.allKeys {
            guard let index = Int(key.stringValue), "\(index)" == key.stringValue, (0...63).contains(index) else {
                throw decoder.invalid("must be a byte position from 0 to 63", at: key)
            }
            guard let value = parseHex(try c.decode(String.self, forKey: key), digits: 2) else {
                throw decoder.invalid("must look like 0xC0", at: key)
            }
            values[index] = UInt8(value)
        }
        try decoder.check(!values.isEmpty, "needs at least one byte")
        self.values = values
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (index, value) in values {
            try c.encode(formatHex(Int(value), digits: 2), forKey: AnyKey("\(index)"))
        }
    }

    public func fit(_ bytes: [UInt8]) -> Bool {
        values.allSatisfy { index, value in index < bytes.count && bytes[index] == value }
    }
}

/// True when a byte has a given value.
public struct FlagField: Codable, Equatable, Sendable {
    public let byte: Int
    public let equals: Int

    enum CodingKeys: String, CodingKey, CaseIterable { case byte, equals }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        byte = try c.decode(Int.self, forKey: .byte)
        try decoder.check((0...63).contains(byte), "must be 0 to 63", at: CodingKeys.byte)
        equals = try c.decode(Int.self, forKey: .equals)
        try decoder.check((0...255).contains(equals), "must be 0 to 255", at: CodingKeys.equals)
    }
}

/// Charging when the byte equals `equals`. With `off` set, any other value is an unknown status.
public struct ChargingField: Codable, Equatable, Sendable {
    public let byte: Int
    public let equals: Int
    public let off: Int?

    enum CodingKeys: String, CodingKey, CaseIterable { case byte, equals, off }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        byte = try c.decode(Int.self, forKey: .byte)
        try decoder.check((0...63).contains(byte), "must be 0 to 63", at: CodingKeys.byte)
        equals = try c.decode(Int.self, forKey: .equals)
        try decoder.check((0...255).contains(equals), "must be 0 to 255", at: CodingKeys.equals)
        off = try c.decodeIfPresent(Int.self, forKey: .off)
        try decoder.check(off.map((0...255).contains) ?? true, "must be 0 to 255", at: CodingKeys.off)
        try decoder.check(off != equals, "must differ from equals", at: CodingKeys.off)
    }
}

/// `(byte >> shiftRight) * multiply + add`
public struct NumberField: Codable, Equatable, Sendable {
    public let byte: Int
    public let shiftRight: Int
    public let multiply: Int
    public let add: Int

    enum CodingKeys: String, CodingKey, CaseIterable { case byte, shiftRight, multiply, add }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        byte = try c.decode(Int.self, forKey: .byte)
        try decoder.check((0...63).contains(byte), "must be 0 to 63", at: CodingKeys.byte)
        shiftRight = try c.decodeIfPresent(Int.self, forKey: .shiftRight) ?? 0
        try decoder.check((0...7).contains(shiftRight), "must be 0 to 7", at: CodingKeys.shiftRight)
        multiply = try c.decodeIfPresent(Int.self, forKey: .multiply) ?? 1
        try decoder.check((1...1000).contains(multiply), "must be 1 to 1000", at: CodingKeys.multiply)
        add = try c.decodeIfPresent(Int.self, forKey: .add) ?? 0
        try decoder.check((0...1000).contains(add), "must be 0 to 1000", at: CodingKeys.add)
    }
}

// MARK: - Battery formats

public enum BatteryFormat: Codable, Equatable, Sendable {
    /// The byte holds 0 to 100.
    case percent(byte: Int)
    /// Two bytes hold millivolts, turned into percent along a curve.
    case voltage(low: Int, high: Int, curve: [CurvePoint])
    /// The byte holds a number of bars out of `max`.
    case steps(byte: Int, max: Int)
    /// The byte holds a code with a known percent.
    case lookup(byte: Int, map: [UInt8: Int])

    public struct CurvePoint: Equatable, Sendable {
        public let millivolts: Int
        public let percent: Int
    }

    private enum Name: String, Codable { case percent, voltage, steps, lookup }
    private enum Endian: String, Codable { case little, big }
    private enum FormatKey: String, CodingKey { case format }
    private enum PercentKeys: String, CodingKey, CaseIterable { case format, byte }
    private enum VoltageKeys: String, CodingKey, CaseIterable { case format, bytes, endian, curve }
    private enum StepsKeys: String, CodingKey, CaseIterable { case format, byte, max }
    private enum LookupKeys: String, CodingKey, CaseIterable { case format, byte, map }

    public init(from decoder: Decoder) throws {
        func position(_ value: Int, _ key: CodingKey) throws -> Int {
            try decoder.check((0...63).contains(value), "must be 0 to 63", at: key)
            return value
        }
        switch try decoder.container(keyedBy: FormatKey.self).decode(Name.self, forKey: .format) {
        case .percent:
            let c = try decoder.strictContainer(PercentKeys.self)
            self = .percent(byte: try position(c.decode(Int.self, forKey: .byte), PercentKeys.byte))

        case .voltage:
            let c = try decoder.strictContainer(VoltageKeys.self)
            let bytes = try c.decode([Int].self, forKey: .bytes)
            try decoder.check(bytes.count == 2 && bytes[0] != bytes[1], "needs two different positions",
                              at: VoltageKeys.bytes)
            for byte in bytes { _ = try position(byte, VoltageKeys.bytes) }
            let little = try c.decode(Endian.self, forKey: .endian) == .little
            let pairs = try c.decode([[Int]].self, forKey: .curve)
            try decoder.check(pairs.count >= 2, "needs at least two points", at: VoltageKeys.curve)
            for pair in pairs {
                try decoder.check(pair.count == 2 && (0...0xFFFF).contains(pair[0]) && (0...100).contains(pair[1]),
                                  "each point must be [mV, percent]", at: VoltageKeys.curve)
            }
            for (a, b) in zip(pairs, pairs.dropFirst()) {
                try decoder.check(a[0] < b[0] && a[1] <= b[1],
                                  "mV must rise and percent must not fall from point to point", at: VoltageKeys.curve)
            }
            self = .voltage(low: little ? bytes[0] : bytes[1], high: little ? bytes[1] : bytes[0],
                            curve: pairs.map { CurvePoint(millivolts: $0[0], percent: $0[1]) })

        case .steps:
            let c = try decoder.strictContainer(StepsKeys.self)
            let max = try c.decode(Int.self, forKey: .max)
            try decoder.check((1...255).contains(max), "must be 1 to 255", at: StepsKeys.max)
            self = .steps(byte: try position(c.decode(Int.self, forKey: .byte), StepsKeys.byte), max: max)

        case .lookup:
            let c = try decoder.strictContainer(LookupKeys.self)
            var map: [UInt8: Int] = [:]
            for (code, percent) in try c.decode([String: Int].self, forKey: .map) {
                guard let value = parseHex(code, digits: 2) else {
                    throw decoder.invalid("code \(code) must look like 0x02", at: LookupKeys.map)
                }
                try decoder.check((0...100).contains(percent), "percent must be 0 to 100", at: LookupKeys.map)
                map[UInt8(value)] = percent
            }
            try decoder.check(!map.isEmpty, "needs at least one code", at: LookupKeys.map)
            self = .lookup(byte: try position(c.decode(Int.self, forKey: .byte), LookupKeys.byte), map: map)
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .percent(let byte):
            var c = encoder.container(keyedBy: PercentKeys.self)
            try c.encode(Name.percent, forKey: .format)
            try c.encode(byte, forKey: .byte)
        case .voltage(let low, let high, let curve):
            var c = encoder.container(keyedBy: VoltageKeys.self)
            try c.encode(Name.voltage, forKey: .format)
            try c.encode([low, high], forKey: .bytes)
            try c.encode(Endian.little, forKey: .endian)
            try c.encode(curve.map { [$0.millivolts, $0.percent] }, forKey: .curve)
        case .steps(let byte, let max):
            var c = encoder.container(keyedBy: StepsKeys.self)
            try c.encode(Name.steps, forKey: .format)
            try c.encode(byte, forKey: .byte)
            try c.encode(max, forKey: .max)
        case .lookup(let byte, let map):
            var c = encoder.container(keyedBy: LookupKeys.self)
            try c.encode(Name.lookup, forKey: .format)
            try c.encode(byte, forKey: .byte)
            let named = map.map { (formatHex(Int($0.key), digits: 2), $0.value) }
            try c.encode(Dictionary(uniqueKeysWithValues: named), forKey: .map)
        }
    }
}

// MARK: - Samples

/// A real message and what the parser must return for it. Quirks are not applied.
public struct Sample: Codable, Equatable, Sendable {
    public let connection: ConnectionKind
    public let bytes: [UInt8]
    public let expect: Expectation
    public let note: String?

    enum CodingKeys: String, CodingKey, CaseIterable { case connection, bytes, expect, note }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self)
        connection = try c.decode(ConnectionKind.self, forKey: .connection)
        try decoder.check(connection == .receiver, "only receiver messages can have samples",
                          at: CodingKeys.connection)
        let text = try c.decode(String.self, forKey: .bytes)
        let parts = text.split(separator: " ", omittingEmptySubsequences: false)
        let parsed = parts.compactMap { part -> UInt8? in
            guard part.utf8.count == 2, part.first != "+", part.first != "-" else { return nil }
            return UInt8(part, radix: 16)
        }
        try decoder.check(parsed.count == parts.count && parts.count <= 64,
                          "must be 1 to 64 hex bytes like \"c0 01 4f 00\"", at: CodingKeys.bytes)
        bytes = parsed
        expect = try c.decode(Expectation.self, forKey: .expect)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        try decoder.check(note?.isEmpty != true, "must not be empty", at: CodingKeys.note)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(connection, forKey: .connection)
        let text = bytes.map { String(formatHex(Int($0), digits: 2).dropFirst(2)).lowercased() }
        try c.encode(text.joined(separator: " "), forKey: .bytes)
        try c.encode(expect, forKey: .expect)
        try c.encodeIfPresent(note, forKey: .note)
    }
}

/// Only the values listed in the file are checked.
public struct Expectation: Codable, Equatable, Sendable {
    public enum Level: Equatable, Sendable {
        case percent(Int)
        /// Written as null: the message holds no usable level.
        case unavailable
    }

    public let battery: Level?
    public let charging: Bool?
    public let online: Bool?
    public let dpi: Int?
    public let stage: Int?

    enum CodingKeys: String, CodingKey, CaseIterable { case battery, charging, online, dpi, stage }

    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(CodingKeys.self, nullable: ["battery"])
        if !c.contains(.battery) {
            battery = nil
        } else if try c.decodeNil(forKey: .battery) {
            battery = .unavailable
        } else {
            let percent = try c.decode(Int.self, forKey: .battery)
            try decoder.check((0...100).contains(percent), "must be 0 to 100", at: CodingKeys.battery)
            battery = .percent(percent)
        }
        charging = try c.decodeIfPresent(Bool.self, forKey: .charging)
        online = try c.decodeIfPresent(Bool.self, forKey: .online)
        dpi = try c.decodeIfPresent(Int.self, forKey: .dpi)
        try decoder.check((dpi ?? 0) >= 0, "must not be negative", at: CodingKeys.dpi)
        stage = try c.decodeIfPresent(Int.self, forKey: .stage)
        try decoder.check((stage ?? 0) >= 0, "must not be negative", at: CodingKeys.stage)
        try decoder.check(!c.allKeys.isEmpty, "needs at least one value")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch battery {
        case .percent(let percent): try c.encode(percent, forKey: .battery)
        case .unavailable: try c.encodeNil(forKey: .battery)
        case nil: break
        }
        try c.encodeIfPresent(charging, forKey: .charging)
        try c.encodeIfPresent(online, forKey: .online)
        try c.encodeIfPresent(dpi, forKey: .dpi)
        try c.encodeIfPresent(stage, forKey: .stage)
    }
}
