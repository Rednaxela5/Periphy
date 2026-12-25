import Foundation

/// Every device the app knows: one per profile, plus the connected Bluetooth devices without one.
public struct DeviceList: Sendable {
    /// Profiles come first, in their own order, then Bluetooth devices by name.
    public private(set) var sessions: [DeviceSession]

    private let matcher: DeviceMatcher
    /// Which session each connected Bluetooth device belongs to.
    private var links: [String: String] = [:]

    public init(profiles: [Profile], saved: (String) -> BatteryState.Saved? = { _ in nil }) {
        matcher = DeviceMatcher(profiles: profiles)
        sessions = profiles.map { DeviceSession(profile: $0, saved: saved($0.id) ?? .init()) }
    }

    /// Changes one device. Unknown IDs are ignored.
    public mutating func update(_ id: String, _ change: (inout DeviceSession) -> [BatteryState.Notice])
        -> [BatteryState.Notice] {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return [] }
        return change(&sessions[index])
    }

    /// Adds the device at its first reading. Returns the ID of the device it belongs to.
    ///
    /// A name that fits exactly one profile joins that profile, so a mouse stays one device in all
    /// its modes. Everything else, including a second device of the same kind, gets its own entry.
    public mutating func bluetooth(_ reading: BluetoothReading, at now: Date) -> (id: String, [BatteryState.Notice]) {
        let id = links[reading.peripheralID] ?? link(reading)
        return (id, update(id) { $0.setBluetooth(reading, at: now) })
    }

    /// The device left Bluetooth. A device without a profile leaves the list.
    /// Returns the ID of the device it belonged to.
    public mutating func bluetoothGone(peripheralID: String, at now: Date) -> String? {
        guard let id = links.removeValue(forKey: peripheralID) else { return nil }
        _ = update(id) { $0.setBluetooth(nil, at: now) }
        sessions.removeAll { $0.id == id && $0.profile == nil }
        return id
    }

    private mutating func link(_ reading: BluetoothReading) -> String {
        let found = matcher.matches(for: DeviceDescription(connection: .bluetooth, name: reading.name))
        if found.count == 1, !links.values.contains(found[0].id) {
            links[reading.peripheralID] = found[0].id
            return found[0].id
        }
        let id = "bluetooth-" + reading.peripheralID
        links[reading.peripheralID] = id
        let session = DeviceSession(id: id, bluetooth: reading)
        func key(_ session: DeviceSession) -> (String, String) { (session.status(at: .distantPast).name, session.id) }
        let new = (reading.name ?? "Bluetooth device", id)
        let index = sessions.firstIndex { $0.profile == nil && key($0) > new } ?? sessions.endIndex
        sessions.insert(session, at: index)
        return id
    }

    /// The devices for the menu: connected ones and those seen before.
    /// With none, the first profile stands in, so the menu can say that nothing is connected.
    public var visible: [DeviceSession] {
        let known = sessions.filter(\.isKnown)
        return known.isEmpty ? Array(sessions.prefix(1)) : known
    }

    /// The device for the menu bar icon: the connected one with the lowest real level. Without one,
    /// a charging device, then the last known level. On a tie the first in the list wins.
    public var primary: DeviceSession? {
        let connected = sessions.filter(\.isConnected)
        func level(_ session: DeviceSession) -> Int? {
            session.state.display.charging ? nil : session.state.display.level
        }
        func lowest(_ list: [DeviceSession]) -> DeviceSession? {
            list.filter { level($0) != nil }.min { level($0)! < level($1)! }
        }
        return lowest(connected)
            ?? connected.first { $0.state.display.charging }
            ?? sessions.filter { level($0) != nil }
                .max { ($0.state.saved.updatedAt ?? .distantPast) < ($1.state.saved.updatedAt ?? .distantPast) }
            ?? connected.first
            ?? sessions.first
    }
}
