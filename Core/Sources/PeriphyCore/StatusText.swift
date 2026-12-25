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

/// Everything shown about one device, worked out from its battery state.
/// The wording follows `reference/python/ajazz_battery.py`.
public struct StatusText: Equatable, Sendable {
    public enum Icon: Hashable, Sendable {
        /// An arc at this level with the device symbol.
        case level(Int)
        /// A bolt. The ring is solid when the real level is not known.
        case charging(level: Int?)
        /// An empty ring with the device symbol.
        case waiting
    }

    public let icon: Icon
    /// Decides the symbol in the ring. Nil if the kind of device is not known.
    public let type: DeviceType?
    /// Text next to the icon. Empty while charging without a real level.
    public let title: String
    public let name: String
    public let id: String
    public let battery: String
    public let updated: String
    /// Nil for devices that never report it.
    public let dpi: String?
    public let connection: String
    /// Nil for devices without a dongle.
    public let dongle: String?

    /// `rememberedName` is shown while a device seen before is not connected.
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
        } else if let level = display.level {
            icon = .level(level)
            title = "\(level)%"
            battery = "Battery: \(level)%"
        } else {
            icon = .waiting
            title = "–"
            battery = "Battery: waiting for a reading"
        }

        name = device?.name ?? rememberedName ?? "Mouse: not connected"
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
        case .wirelessAsleep: connection = "Connection: wireless, mouse asleep"
        case .none: connection = "Connection: waiting for the mouse"
        }
        dongle = donglePresent.map { $0 ? "Dongle: connected" : "Dongle: not found" }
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
