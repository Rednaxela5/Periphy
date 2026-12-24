import Foundation

/// One supported device: its profile, its battery state and which of its USB connections are present.
public struct DeviceSession: Sendable {
    public let profile: Profile
    public private(set) var state: BatteryState
    public private(set) var donglePresent = false
    public private(set) var wiredPresent = false

    private let parser: MessageParser?

    public init(profile: Profile, saved: BatteryState.Saved = .init()) {
        self.profile = profile
        state = BatteryState(profile: profile, saved: saved)
        parser = profile.connections.receiver.map(MessageParser.init)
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

    /// A raw message from the dongle's vendor interface.
    public mutating func receive(_ bytes: [UInt8], at now: Date) -> [BatteryState.Notice] {
        guard let parser else { return [] }
        return state.apply(.message(parser.parse(bytes)), at: now)
    }

    public mutating func tick(at now: Date) -> [BatteryState.Notice] {
        state.apply(.tick, at: now)
    }

    public func status(at now: Date) -> StatusText {
        StatusText(display: state.display, device: device,
                   rememberedName: state.saved == .init() ? nil : profile.name,
                   donglePresent: donglePresent, now: now)
    }

    /// The connection in use. The profile's name is used, because dongles often have a generic one.
    private var device: ConnectedDevice? {
        func device(_ kind: ConnectionKind, _ match: HIDMatch?) -> ConnectedDevice? {
            match.map { .init(connection: kind, name: profile.name, vendorID: $0.vendorID, productID: $0.productID) }
        }
        if wiredPresent { return device(.usb, profile.connections.usb?.match) }
        if donglePresent { return device(.receiver, profile.connections.receiver?.match) }
        return nil
    }

    /// The device to show: a connected one first, then the one updated last.
    public static func current(of sessions: [DeviceSession]) -> DeviceSession? {
        func rank(_ session: DeviceSession) -> (Int, Date) {
            (session.device == nil ? 0 : 1, session.state.saved.updatedAt ?? .distantPast)
        }
        // On a tie the first one wins, so the choice does not change by itself.
        return sessions.reduce(nil as DeviceSession?) { best, next in
            guard let best else { return next }
            return rank(next) > rank(best) ? next : best
        }
    }
}
