/// A game controller as Apple's GameController framework lists it.
public struct ControllerReading: Equatable, Sendable {
    public enum State: Equatable, Sendable { case unknown, onBattery, charging, full }

    public var name: String
    /// The kind of controller, such as "DualShock 4".
    public var category: String
    /// 0 to 100, or nil if macOS gives no battery.
    public var level: Int?
    public var state: State

    public init(name: String, category: String, level: Int?, state: State) {
        self.name = name
        self.category = category
        self.level = level
        self.state = state
    }

    /// Receivers always say this, because they are on USB. A controller charging at 100% says it too.
    var looksLikeReceiver: Bool { level == 100 && (state == .charging || state == .full) }
}

/// A gamepad as macOS lists it, known without opening it.
public struct Gamepad: Hashable, Sendable {
    public var vendorID: Int
    public var productID: Int
    public var product: String?
    public var manufacturer: String?
    public var serial: String?
    public var locationID: Int?
    /// False for a gamepad on Bluetooth.
    public var isUSB: Bool

    public init(vendorID: Int, productID: Int, product: String?, manufacturer: String? = nil,
                serial: String? = nil, locationID: Int? = nil, isUSB: Bool = true) {
        self.vendorID = vendorID
        self.productID = productID
        self.product = product
        self.manufacturer = manufacturer
        self.serial = serial
        self.locationID = locationID
        self.isUSB = isUSB
    }
}

/// One game controller, as the menu shows it.
public struct Controller: Equatable, Sendable, Identifiable {
    public enum Battery: Equatable, Sendable {
        case level(Int)
        case charging(level: Int, full: Bool)
        /// The reason comes from the profile, if one fits.
        case notReported(reason: String?)
    }

    /// A `DeviceKey`. Stays the same while the controller is connected, and when it comes back.
    public let id: String
    public let name: String
    /// The kind of controller, such as "DualShock 4". Nil if nothing tells.
    public let kind: String?
    public let connection: ConnectionKind
    public let vendorID: Int?
    public let productID: Int?
    public let battery: Battery
}

/// Works out which controllers there are and which of them are only 2.4GHz receivers.
///
/// Follows `ControllerWatcher` in `reference/python/periphy_prototype.py`, except for the
/// differences listed in CLAUDE.md.
public struct ControllerRules: Sendable {
    /// USB IDs of the kinds macOS knows. Receivers pretend to be one of these.
    private static let usbIDs: [(category: String, vendorID: Int, productIDs: [Int])] = [
        ("DualShock 4", 0x054C, [0x05C4, 0x09CC]),
        ("DualSense", 0x054C, [0x0CE6]),
        ("Switch Pro Controller", 0x057E, [0x2009]),
    ]

    private let matcher: DeviceMatcher

    public init(profiles: [Profile]) {
        matcher = DeviceMatcher(profiles: profiles.filter { $0.type == .controller })
    }

    /// Controllers with their own entry come first, by name, then the receivers by ID.
    public func controllers(readings: [ControllerReading], gamepads: [Gamepad]) -> [Controller] {
        // macOS lists devices in no fixed order.
        var unclaimed = gamepads.filter(\.isUSB).sorted { Self.sortKey($0) < Self.sortKey($1) }

        /// Takes one USB gamepad that fits, preferring one with the same name.
        func claim(_ name: String, where fits: (Gamepad) -> Bool) -> Gamepad? {
            let index = unclaimed.firstIndex { fits($0) && $0.product == name } ?? unclaimed.firstIndex(where: fits)
            return index.map { unclaimed.remove(at: $0) }
        }

        // macOS lists a Bluetooth controller as a gamepad with the same name, so that one is no receiver.
        // A receiver may borrow the name, so take the reading that does not look like one.
        var readings = readings
        var others: [(reading: ControllerReading, bluetooth: Gamepad?)] = []
        for gamepad in gamepads.filter({ !$0.isUSB }).sorted(by: { Self.sortKey($0) < Self.sortKey($1) }) {
            let named = readings.indices.filter { readings[$0].name == gamepad.product }
            guard let index = named.first(where: { !readings[$0].looksLikeReceiver }) ?? named.first else { continue }
            others.append((readings.remove(at: index), gamepad))
        }

        // Receivers claim their USB gamepad before other controllers can take it.
        var receivers: [Gamepad] = []
        for reading in readings {
            if reading.looksLikeReceiver,
               let gamepad = claim(reading.name, where: { Self.category(of: $0) == reading.category }) {
                receivers.append(gamepad)
            } else {
                others.append((reading, nil))
            }
        }

        var own: [Controller] = []
        var seen: [String: Int] = [:]
        func unique(_ key: String) -> String {
            seen[key, default: 0] += 1
            return seen[key] == 1 ? key : "\(key)-\(seen[key]!)"
        }
        for (reading, bluetooth) in others.sorted(by: {
            ($0.reading.name, $0.reading.category) < ($1.reading.name, $1.reading.category)
        }) {
            // A controller running on its battery is not on a cable, so it accounts for no USB gamepad.
            let wired = bluetooth != nil || reading.state == .onBattery ? nil : claim(reading.name) {
                Self.category(of: $0) == reading.category || $0.product == reading.name
            }
            let ids = wired ?? bluetooth
            own.append(Controller(
                id: unique(DeviceKey.controller(name: reading.name, category: reading.category, serial: ids?.serial)),
                name: reading.name, kind: reading.category,
                connection: wired == nil ? .bluetooth : .usb, vendorID: ids?.vendorID, productID: ids?.productID,
                battery: Self.battery(of: reading)))
        }

        // What is left was not listed by GameController: it lists only one of several identical receivers.
        let dongles = (receivers + unclaimed).sorted { Self.sortKey($0) < Self.sortKey($1) }
        return own + dongles.map { gamepad in
            Controller(
                id: unique(DeviceKey.receiver(vendorID: gamepad.vendorID, productID: gamepad.productID,
                                              locationID: gamepad.locationID)),
                name: "\(gamepad.product ?? "Controller") (2.4GHz receiver)",
                kind: Self.category(of: gamepad) ?? gamepad.manufacturer, connection: .receiver,
                vendorID: gamepad.vendorID, productID: gamepad.productID,
                battery: .notReported(reason: reason(for: gamepad)))
        }
    }

    private static func battery(of reading: ControllerReading) -> Controller.Battery {
        // 0% in an unknown state is what GameController says before it knows anything.
        guard let level = reading.level, !(level == 0 && reading.state == .unknown) else {
            return .notReported(reason: nil)
        }
        switch reading.state {
        case .charging: return .charging(level: level, full: false)
        case .full: return .charging(level: level, full: true)
        case .onBattery, .unknown: return .level(level)
        }
    }

    private func reason(for gamepad: Gamepad) -> String? {
        matcher.matches(for: DeviceDescription(
            connection: .receiver, vendorID: gamepad.vendorID, productID: gamepad.productID,
            name: gamepad.product, manufacturer: gamepad.manufacturer))
            .first?.connections.receiver?.reason
    }

    private static func category(of gamepad: Gamepad) -> String? {
        usbIDs.first { $0.vendorID == gamepad.vendorID && $0.productIDs.contains(gamepad.productID) }?.category
    }

    private static func sortKey(_ gamepad: Gamepad) -> (Int, Int, String, String, Int) {
        (gamepad.vendorID, gamepad.productID, gamepad.product ?? "", gamepad.manufacturer ?? "", gamepad.locationID ?? 0)
    }
}
