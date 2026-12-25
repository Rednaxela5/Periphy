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

    let name: String
    private let parser: MessageParser?
    private var bluetooth: BluetoothReading?

    public init(profile: Profile, saved: BatteryState.Saved = .init()) {
        id = profile.id
        self.profile = profile
        type = profile.type
        name = profile.name
        state = BatteryState(profile: profile, saved: saved)
        parser = profile.connections.receiver.map(MessageParser.init)
    }

    /// A Bluetooth device without a profile.
    init(id: String, bluetooth reading: BluetoothReading, warnedLow: Bool = false) {
        self.id = id
        profile = nil
        type = reading.type
        name = reading.name ?? "Bluetooth device"
        var saved = BatteryState.Saved()
        saved.warnedLow = warnedLow
        state = BatteryState(saved: saved)
        parser = nil
    }

    /// `kind` is `.receiver` or `.usb`. Bluetooth has readings instead of presence.
    public mutating func setPresent(_ kind: ConnectionKind, _ present: Bool, at now: Date) -> [BatteryState.Notice] {
        switch kind {
        case .receiver:
            donglePresent = present
            return state.apply(.receiverPresent(present), at: now)
        case .usb:
            wiredPresent = present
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
                   rememberedName: state.saved == .init() ? nil : name,
                   donglePresent: profile?.connections.receiver == nil ? nil : donglePresent,
                   showsDPI: profile?.reportsDPI ?? false, now: now)
    }

    /// The connection in use: wired first, then Bluetooth, then the dongle.
    /// The profile's name is used, because dongles often have a generic one.
    private var device: ConnectedDevice? {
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

private extension Profile {
    var reportsDPI: Bool {
        connections.receiver?.messages.contains { if case .dpi = $0 { return true } else { return false } } ?? false
    }
}
