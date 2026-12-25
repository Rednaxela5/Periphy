import Foundation

/// One device in the menu.
public struct DeviceEntry: Equatable, Sendable, Identifiable {
    public let id: String
    public let status: StatusText

    public init(id: String, status: StatusText) {
        self.id = id
        self.status = status
    }
}

/// Something worth telling the user about a device.
public struct DeviceNotice: Equatable, Sendable {
    public let deviceID: String
    public let name: String
    public let notice: BatteryState.Notice
}

/// Every device the app knows: one per profile, the connected Bluetooth devices without one,
/// and the connected game controllers.
public struct DeviceList: Sendable {
    /// Profiles come first, in their own order, then Bluetooth devices by name.
    /// Game controllers are not in here, because several can share one profile.
    public private(set) var sessions: [DeviceSession]
    public private(set) var controllers: [Controller] = []

    private let matcher: DeviceMatcher
    private let controllerRules: ControllerRules
    private let lowBatteryThreshold = BatteryState.defaultLowBatteryThreshold
    private var controllersReadAt = Date.distantPast
    /// Which session each connected Bluetooth device belongs to.
    private var links: [String: String] = [:]
    /// Devices without saved state that were low when last seen, so coming back does not warn again.
    private var warnedLow: Set<String> = []

    public init(profiles: [Profile], saved: (String) -> BatteryState.Saved? = { _ in nil }) {
        matcher = DeviceMatcher(profiles: profiles)
        controllerRules = ControllerRules(profiles: profiles)
        sessions = profiles.filter { $0.type != .controller }
            .map { DeviceSession(profile: $0, saved: saved($0.id) ?? .init()) }
    }

    /// Changes one device. Unknown IDs are ignored.
    public mutating func update(_ id: String, _ change: (inout DeviceSession) -> [BatteryState.Notice])
        -> [DeviceNotice] {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return [] }
        return change(&sessions[index]).map { DeviceNotice(deviceID: id, name: sessions[index].name, notice: $0) }
    }

    /// Adds the device at its first reading.
    ///
    /// A name that fits exactly one profile joins that profile, so a mouse stays one device in all
    /// its modes. Everything else, including a second device of the same kind, gets its own entry.
    /// Game controllers are ignored: their level comes from the GameController framework.
    public mutating func bluetooth(_ reading: BluetoothReading, at now: Date) -> [DeviceNotice] {
        guard let id = links[reading.peripheralID] ?? link(reading) else { return [] }
        return update(id) { $0.setBluetooth(reading, at: now) }
    }

    /// The device left Bluetooth. A device without a profile leaves the list.
    public mutating func bluetoothGone(peripheralID: String, at now: Date) {
        guard let id = links.removeValue(forKey: peripheralID) else { return }
        _ = update(id) { $0.setBluetooth(nil, at: now) }
        guard let index = sessions.firstIndex(where: { $0.id == id && $0.profile == nil }) else { return }
        remember(id, isLow: sessions.remove(at: index).state.saved.warnedLow)
    }

    private mutating func link(_ reading: BluetoothReading) -> String? {
        let found = matcher.matches(for: DeviceDescription(connection: .bluetooth, name: reading.name))
        if reading.type == .controller || found.contains(where: { $0.type == .controller }) { return nil }
        if found.count == 1, !links.values.contains(found[0].id) {
            links[reading.peripheralID] = found[0].id
            return found[0].id
        }
        let id = "bluetooth-" + reading.peripheralID
        links[reading.peripheralID] = id
        let session = DeviceSession(id: id, bluetooth: reading, warnedLow: warnedLow.contains(id))
        let index = sessions.firstIndex { $0.profile == nil && ($0.name, $0.id) > (session.name, id) }
        sessions.insert(session, at: index ?? sessions.endIndex)
        return id
    }

    /// Replaces the game controllers with what macOS lists now.
    public mutating func setControllers(readings: [ControllerReading], gamepads: [Gamepad],
                                        at now: Date) -> [DeviceNotice] {
        controllers = controllerRules.controllers(readings: readings, gamepads: gamepads)
        controllersReadAt = now
        var notices: [DeviceNotice] = []
        for controller in controllers {
            guard case .level(let level) = controller.battery else { continue }
            let isLow = level <= lowBatteryThreshold
            if isLow, !warnedLow.contains(controller.id) {
                notices.append(DeviceNotice(deviceID: controller.id, name: controller.name,
                                            notice: .lowBattery(percent: level)))
            }
            remember(controller.id, isLow: isLow)
        }
        return notices
    }

    private mutating func remember(_ id: String, isLow: Bool) {
        if isLow { warnedLow.insert(id) } else { warnedLow.remove(id) }
    }

    // MARK: What to show

    /// The devices for the menu: connected ones and those seen before.
    /// With none, the first profile stands in, so the menu can say that nothing is connected.
    public func visible(at now: Date) -> [DeviceEntry] {
        let known = candidates(at: now).filter(\.isKnown)
        return (known.isEmpty ? Array(candidates(at: now).prefix(1)) : known).map(\.entry)
    }

    /// The device for the menu bar icon: the connected one with the lowest real level. Without one,
    /// a charging device, then the last known level. On a tie the first in the list wins.
    public func primary(at now: Date) -> DeviceEntry? {
        let all = candidates(at: now)
        let connected = all.filter(\.isConnected)
        return (connected.filter { $0.level != nil }.min { $0.level! < $1.level! }
            ?? connected.first(where: \.isCharging)
            ?? all.filter { $0.level != nil }.max { $0.updatedAt < $1.updatedAt }
            ?? connected.first
            ?? all.first)?.entry
    }

    private struct Candidate {
        let entry: DeviceEntry
        let isKnown: Bool
        let isConnected: Bool
        let isCharging: Bool
        /// The real level. Nil while charging.
        let level: Int?
        let updatedAt: Date
    }

    private func candidates(at now: Date) -> [Candidate] {
        sessions.map { session in
            let display = session.state.display
            return Candidate(entry: DeviceEntry(id: session.id, status: session.status(at: now)),
                             isKnown: session.isKnown, isConnected: session.isConnected,
                             isCharging: display.charging, level: display.charging ? nil : display.level,
                             updatedAt: display.updatedAt ?? .distantPast)
        } + controllers.map { controller in
            var level: Int?
            var isCharging = false
            switch controller.battery {
            case .level(let value): level = value
            case .charging: isCharging = true
            case .notReported: break
            }
            let status = StatusText(controller: controller, updatedAt: controllersReadAt, now: now)
            return Candidate(entry: DeviceEntry(id: controller.id, status: status), isKnown: true, isConnected: true,
                             isCharging: isCharging, level: level, updatedAt: controllersReadAt)
        }
    }
}
