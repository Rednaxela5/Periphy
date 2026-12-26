import Foundation

/// The device shown in the menu, as macOS reports it.
public struct ConnectedDevice: Equatable, Sendable {
    public var connection: ConnectionKind
    public var name: String
    public var vendorID: Int?
    public var productID: Int?

    public init(connection: ConnectionKind, name: String, vendorID: Int? = nil, productID: Int? = nil) {
        self.connection = connection
        self.name = name
        self.vendorID = vendorID
        self.productID = productID
    }
}

/// Everything shown about one device.
/// The wording follows `reference/python/periphy_prototype.py`.
public struct StatusText: Equatable, Sendable {
    public enum Icon: Hashable, Sendable {
        /// An arc at this level with the device symbol.
        case level(Int)
        /// A bolt. The ring is solid when the real level is not known.
        case charging(level: Int?)
        /// An empty ring with the device symbol.
        case waiting
    }

    /// One line of the device's submenu.
    public struct Detail: Equatable, Sendable {
        public let text: String
        /// False for lines shown smaller and in grey.
        public let isPrimary: Bool
    }

    public let icon: Icon
    /// Decides the symbol in the ring. Nil if the kind of device is not known.
    public let type: DeviceType?
    /// Text next to the icon. Empty while charging without a real level.
    public let title: String
    /// The level or state in the device's menu row.
    public let value: String
    public let name: String
    /// The kind of game controller. Nil for other devices.
    public let kind: String?
    public let id: String
    public let battery: String
    /// Why there is no level, if a profile says so.
    public let reason: String?
    /// Nil for devices that never report a level.
    public let updated: String?
    /// Nil for devices that never report it.
    public let dpi: String?
    /// Nil if the ID line already says it all.
    public let connection: String?
    /// Nil for devices without a dongle.
    public let dongle: String?

    /// `rememberedName` is shown while the device is not connected.
    /// `donglePresent` is nil for a device without a dongle.
    public init(display: BatteryState.Display, type: DeviceType? = .mouse, device: ConnectedDevice?,
                rememberedName: String? = nil, donglePresent: Bool?, showsDPI: Bool = true, now: Date) {
        self.type = type
        if display.charging {
            icon = .charging(level: display.level)
            title = display.level.map { "\($0)%" } ?? ""
            let time = display.chargingSince.map { " for " + Self.duration(from: $0, to: now) } ?? ""
            let level = display.level.map { ", \($0)%" } ?? ""
            battery = "Battery: charging\(time)\(level)"
            value = "charging"
        } else if let level = display.level {
            icon = .level(level)
            title = "\(level)%"
            battery = "Battery: \(level)%"
            value = title
        } else {
            icon = .waiting
            title = "–"
            battery = "Battery: waiting for a reading"
            value = title
        }

        let noun = type?.noun ?? "device"
        name = device?.name ?? rememberedName ?? "\(noun.prefix(1).uppercased() + noun.dropFirst()) (not connected)"
        kind = nil
        reason = nil
        id = device.map(Self.idText) ?? "ID —"
        updated = "Updated: " + (display.updatedAt.map { Self.age(of: $0, at: now) } ?? "never")
        if !showsDPI {
            dpi = nil
        } else if let value = display.dpi {
            dpi = "DPI: \(value)" + (display.stage.map { " (stage \($0))" } ?? "")
        } else {
            dpi = "DPI: unknown"
        }
        switch display.connection {
        case .bluetooth: connection = "Connection: Bluetooth"
        case .wired: connection = "Connection: wired (USB-C)" + (display.charging ? ", charging" : "")
        case .wireless: connection = "Connection: wireless (2.4GHz)"
        case .wirelessAsleep: connection = "Connection: wireless, \(noun) asleep"
        case .none: connection = "Connection: waiting for the \(noun)"
        }
        dongle = donglePresent.map { $0 ? "Dongle: connected" : "Dongle: not found" }
    }

    /// `updatedAt` is when the level was last read.
    public init(controller: Controller, customName: String? = nil, updatedAt: Date, now: Date) {
        type = .controller
        name = customName ?? controller.name
        kind = controller.kind.map { "Type: \($0)" }
        id = Self.idText(.init(connection: controller.connection, name: name,
                               vendorID: controller.vendorID, productID: controller.productID))
        dpi = nil
        dongle = nil
        let age = "Updated: " + Self.age(of: updatedAt, at: now)
        switch controller.battery {
        case .level(let level):
            icon = .level(level)
            title = "\(level)%"
            value = title
            battery = "Battery: \(level)%"
            reason = nil
            updated = age
        case .charging(let level, let full):
            icon = .charging(level: level)
            title = ""
            value = "charging"
            battery = "Battery: \(full ? "full" : "charging"), \(level)%"
            reason = nil
            updated = age
        case .notReported(let text):
            icon = .waiting
            title = "n/a"
            value = title
            battery = "Battery: not reported " + (controller.connection == .receiver ? "over the receiver" : "by macOS")
            reason = text
            updated = nil
        }
        switch controller.connection {
        case .bluetooth: connection = "Connection: Bluetooth"
        case .usb: connection = "Connection: wired (USB-C)"
        case .receiver: connection = nil
        }
    }

    /// The title of the device's menu row.
    public var row: String { "\(name)   \(value)" }

    /// The lines of the device's submenu.
    public var details: [Detail] {
        let lines: [(String?, Bool)] = [
            (kind, false), (id, false), (battery, true), (reason, false), (updated, false), (dpi, false),
            (connection, true), (dongle, false),
        ]
        return lines.compactMap { text, isPrimary in text.map { Detail(text: $0, isPrimary: isPrimary) } }
    }

    private static func idText(_ device: ConnectedDevice) -> String {
        let numbers: String
        if let vendor = device.vendorID, let product = device.productID {
            numbers = [vendor, product].map { formatHex($0, digits: 4).dropFirst(2) }.joined(separator: ":")
        } else {
            numbers = "—"
        }
        switch device.connection {
        case .bluetooth: return "ID \(numbers) · Bluetooth"
        case .usb: return "ID \(numbers) · USB-C"
        case .receiver: return "ID \(numbers) · via 2.4GHz receiver"
        }
    }

    static func age(of date: Date, at now: Date) -> String {
        let minutes = Self.minutes(from: date, to: now)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        return hours < 48 ? "\(hours) h ago" : "\(hours / 24) days ago"
    }

    static func duration(from date: Date, to now: Date) -> String {
        let minutes = Self.minutes(from: date, to: now)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// Never negative, in case the clock was set back.
    private static func minutes(from date: Date, to now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(date) / 60))
    }
}
