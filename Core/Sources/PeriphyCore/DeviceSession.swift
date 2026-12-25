import Foundation

/// One device: its battery state and how it is connected now.
/// It has a profile, or is a Bluetooth device that needs none.
public struct DeviceSession: Sendable, Identifiable {
    public let id: String
    public let profile: Profile?
    public let type: DeviceType?
    public private(set) var state: BatteryState
    public private(set) var donglePresent = false
    public private(set) var wiredPresent = false

    /// Remembered names and the user's choices.
    var record: DeviceRecord {
        didSet { applyChoices() }
    }

    private let parser: MessageParser?
    private var bluetooth: BluetoothReading?
    /// The product names of the dongle and of the device on the cable.
    private var dongleName: String?
    private var wiredName: String?

    public init(profile: Profile, saved: BatteryState.Saved = .init(), record: DeviceRecord = .init()) {
        id = profile.id
        self.profile = profile
        type = profile.type
        self.record = record
        state = BatteryState(profile: profile, saved: saved)
        parser = profile.connections.receiver.map(MessageParser.init)
        applyChoices()
    }

    /// A Bluetooth device without a profile.
    init(id: String, bluetooth reading: BluetoothReading, warnedLow: Bool = false,
         record: DeviceRecord = .init()) {
        self.id = id
        profile = nil
        type = reading.type
        self.record = record
        var saved = BatteryState.Saved()
        saved.warnedLow = warnedLow
        state = BatteryState(saved: saved)
        parser = nil
        bluetooth = reading
        applyChoices()
    }

    private mutating func applyChoices() {
        state.lowBatteryThreshold = record.lowBatteryThreshold ?? BatteryState.defaultLowBatteryThreshold
        state.chargeReminderHours = record.chargeReminderHours ?? defaultReminderHours
    }

    var defaultReminderHours: Double {
        profile?.chargeReminderHours ?? BatteryState.defaultChargeReminderHours
    }

    /// `kind` is `.receiver` or `.usb`. Bluetooth has readings instead of presence.
    /// `name` is the USB product name.
    public mutating func setPresent(_ kind: ConnectionKind, _ present: Bool, name: String? = nil,
                                    at now: Date) -> [BatteryState.Notice] {
        switch kind {
        case .receiver:
            donglePresent = present
            dongleName = name
            return state.apply(.receiverPresent(present), at: now)
        case .usb:
            wiredPresent = present
            wiredName = name
            return state.apply(.wiredPresent(present), at: now)
        case .bluetooth:
            return []
        }
    }

    /// A Bluetooth reading, or nil when the device leaves Bluetooth.
    public mutating func setBluetooth(_ reading: BluetoothReading?, at now: Date) -> [BatteryState.Notice] {
        bluetooth = reading
        return state.apply(.bluetoothLevel(reading?.level), at: now)
    }

    /// A raw message from the dongle's vendor interface.
    public mutating func receive(_ bytes: [UInt8], at now: Date) -> [BatteryState.Notice] {
        guard let parser else { return [] }
        return state.apply(.message(parser.parse(bytes)), at: now)
    }

    public mutating func tick(at now: Date) -> [BatteryState.Notice] {
        state.apply(.tick, at: now)
    }

    public var isConnected: Bool { device != nil }

    /// Whether there is anything to show: it is connected, or was seen before.
    public var isKnown: Bool { isConnected || state.saved != .init() }

    public func status(at now: Date) -> StatusText {
        StatusText(display: state.display, type: type, device: device,
                   rememberedName: record.name ?? record.learnedName,
                   donglePresent: profile?.connections.receiver == nil ? nil : donglePresent,
                   showsDPI: profile?.reportsDPI ?? false, now: now)
    }

    /// The name of the connection in use, without the user's own name for the device.
    /// A dongle's own name says little, so a name learned over the cable or Bluetooth goes first.
    var detectedName: String? {
        guard let profile else { return bluetooth?.name ?? "Bluetooth device" }
        if wiredPresent { return wiredName ?? record.learnedName ?? profile.name }
        if let bluetooth { return bluetooth.name ?? record.learnedName ?? profile.name }
        if donglePresent {
            return record.learnedName ?? dongleName ?? profile.connections.receiver?.match.product ?? "Wireless receiver"
        }
        return record.learnedName
    }

    /// The connection in use: wired first, then Bluetooth, then the dongle.
    private var device: ConnectedDevice? {
        let name = record.name ?? detectedName ?? ""
        func device(_ kind: ConnectionKind, _ match: HIDMatch?) -> ConnectedDevice? {
            match.map { .init(connection: kind, name: name, vendorID: $0.vendorID, productID: $0.productID) }
        }
        if wiredPresent { return device(.usb, profile?.connections.usb?.match) }
        if let bluetooth {
            return .init(connection: .bluetooth, name: name,
                         vendorID: bluetooth.vendorID, productID: bluetooth.productID)
        }
        if donglePresent { return device(.receiver, profile?.connections.receiver?.match) }
        return nil
    }
}

extension Profile {
    /// Whether the app can know that the device charges, so a charge reminder makes sense.
    var reportsCharging: Bool {
        connections.usb != nil || connections.receiver?.messages.contains {
            if case .battery(let rule) = $0 { return rule.charging != nil } else { return false }
        } ?? false
    }

    var reportsDPI: Bool {
        connections.receiver?.messages.contains { if case .dpi = $0 { return true } else { return false } } ?? false
    }
}
