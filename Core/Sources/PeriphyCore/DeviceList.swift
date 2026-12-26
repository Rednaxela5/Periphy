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

    public init(deviceID: String, name: String, notice: BatteryState.Notice) {
        self.deviceID = deviceID
        self.name = name
        self.notice = notice
    }
}

/// A profile's device or dongle on USB.
public struct USBDevice: Equatable, Sendable {
    public let key: String
    public let name: String?

    public init(key: String, name: String?) {
        self.key = key
        self.name = name
    }
}

/// One device in the settings window.
public struct DeviceOptions: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// The name shown if the user chooses none.
    public let detectedName: String
    public let customName: String
    public let isConnected: Bool
    /// Nil for a device that never reports a level.
    public let lowBatteryThreshold: Int?
    /// Nil for a device that never says it is charging, or says itself when it is full.
    public let chargeReminderHours: Double?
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
    /// Remembered names, keys and choices. Save them when they change.
    public private(set) var settings: AppSettings
    private var controllersReadAt = Date.distantPast
    /// Which session each connected Bluetooth device belongs to.
    private var links: [String: String] = [:]
    /// Devices without saved state that were low when last seen, so coming back does not warn again.
    private var warnedLow: Set<String> = []

    public init(profiles: [Profile], settings: AppSettings = .init(), saved: (String) -> BatteryState.Saved? = { _ in nil }) {
        matcher = DeviceMatcher(profiles: profiles)
        controllerRules = ControllerRules(profiles: profiles)
        self.settings = settings
        sessions = profiles.filter { $0.type != .controller }.map {
            DeviceSession(profile: $0, saved: saved($0.id) ?? .init(), record: settings.devices[$0.id] ?? .init())
        }
    }

    /// The same devices with other profiles. Connections have to be reported again.
    /// `saved` is asked only for profiles that were not in use yet.
    public func reloaded(profiles: [Profile], saved: (String) -> BatteryState.Saved?) -> DeviceList {
        let states = Dictionary(uniqueKeysWithValues: sessions.filter { $0.profile != nil }.map { ($0.id, $0.state.saved) })
        var new = DeviceList(profiles: profiles, settings: settings) { states[$0] ?? saved($0) }
        new.warnedLow = warnedLow.union(sessions.filter { $0.profile == nil && $0.state.saved.warnedLow }.map(\.id))
        return new
    }

    /// Changes one device. Unknown IDs are ignored.
    public mutating func update(_ id: String, _ change: (inout DeviceSession) -> [BatteryState.Notice])
        -> [DeviceNotice] {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return [] }
        return change(&sessions[index]).map {
            DeviceNotice(deviceID: id, name: sessions[index].status(at: .distantPast).name, notice: $0)
        }
    }

    /// The profile's dongle or the device on a cable appeared, or left if `device` is nil.
    public mutating func usb(_ profileID: String, _ kind: ConnectionKind, _ device: USBDevice?,
                             at now: Date) -> [DeviceNotice] {
        if let device {
            changeRecord(profileID) { record in
                if !record.keys.contains(device.key) { record.keys.append(device.key) }
                if kind == .usb, let name = device.name { record.wiredName = name }
            }
        }
        return update(profileID) { $0.setPresent(kind, device != nil, name: device?.name, at: now) }
    }

    /// Adds the device at its first reading.
    ///
    /// A name that fits exactly one profile joins that profile, so a mouse stays one device in all
    /// its modes. If another device of that kind is connected already, the newcomer is a second one:
    /// it gets its own entry, now and from then on. Everything else gets its own entry too.
    /// Game controllers are ignored: their level comes from the GameController framework.
    public mutating func bluetooth(_ reading: BluetoothReading, at now: Date) -> [DeviceNotice] {
        guard let id = links[reading.peripheralID] ?? link(reading) else { return [] }
        if sessions.contains(where: { $0.id == id && $0.profile != nil }), let name = reading.name {
            changeRecord(id) { $0.bluetoothName = name }
        }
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
        let id = DeviceKey.bluetooth(reading.peripheralID)
        if found.count == 1, settings.devices[id]?.isSeparate != true {
            let profileID = found[0].id
            if !links.values.contains(profileID) {
                links[reading.peripheralID] = profileID
                changeRecord(profileID) { if !$0.keys.contains(id) { $0.keys.append(id) } }
                return profileID
            }
            changeRecord(profileID) { $0.keys.removeAll { $0 == id } }
            changeRecord(id) { $0.isSeparate = true }
        }
        links[reading.peripheralID] = id
        let session = DeviceSession(id: id, bluetooth: reading, warnedLow: warnedLow.contains(id),
                                    record: settings.devices[id] ?? .init())
        func sortKey(_ session: DeviceSession) -> (String, String) { (session.detectedName ?? "", session.id) }
        let index = sessions.firstIndex { $0.profile == nil && sortKey($0) > sortKey(session) }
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
            let record = settings.devices[controller.id]
            let isLow = level <= record?.lowBatteryThreshold ?? BatteryState.defaultLowBatteryThreshold
            if isLow, !warnedLow.contains(controller.id) {
                notices.append(DeviceNotice(deviceID: controller.id, name: record?.name ?? controller.name,
                                            notice: .lowBattery(percent: level)))
            }
            remember(controller.id, isLow: isLow)
        }
        return notices
    }

    private mutating func remember(_ id: String, isLow: Bool) {
        if isLow { warnedLow.insert(id) } else { warnedLow.remove(id) }
    }

    // MARK: Settings

    public mutating func setShowsText(_ shows: Bool) { settings.showsText = shows }

    /// Nil means automatic.
    public mutating func pin(_ id: String?) {
        settings.pinnedDeviceID = id
        if let id { choose(id) { _ in } }
    }

    /// Blank means the detected name.
    public mutating func rename(_ id: String, to name: String) {
        choose(id) { $0.customName = name.isEmpty ? nil : name }
    }

    public mutating func setLowBatteryThreshold(_ id: String, _ percent: Int) {
        choose(id) { $0.lowBatteryThreshold = percent }
    }

    public mutating func setChargeReminderHours(_ id: String, _ hours: Double) {
        choose(id) { $0.chargeReminderHours = hours }
    }

    /// Nil means to ask again.
    public mutating func chooseProfile(_ source: ProfileSource?, forLearned id: String) {
        settings.profileChoices[id] = source
    }

    /// Takes over the names from the tutorial, so the device does not start out as "Wireless-Receiver".
    /// The user's own name is kept only if the device does not report it itself.
    public mutating func learned(_ id: String, name: String, wiredName: String?, bluetoothName: String?) {
        changeRecord(id) { record in
            record.wiredName = wiredName ?? record.wiredName
            record.bluetoothName = bluetoothName ?? record.bluetoothName
            record.customName = name == record.learnedName ? nil : name
        }
    }

    /// Also remembers the name of a device without a profile, so the settings can list it while it is away.
    private mutating func choose(_ id: String, _ change: (inout DeviceRecord) -> Void) {
        let hasProfile = sessions.contains { $0.id == id && $0.profile != nil }
        let device = options().first { $0.id == id }
        changeRecord(id) { record in
            change(&record)
            if !hasProfile, let device, device.isConnected { record.bluetoothName = device.detectedName }
        }
    }

    private mutating func changeRecord(_ id: String, _ change: (inout DeviceRecord) -> Void) {
        let old = settings.devices[id]
        var record = old ?? .init()
        change(&record)
        guard record != old else { return }
        settings.devices[id] = record
        if let index = sessions.firstIndex(where: { $0.id == id }) { sessions[index].record = record }
    }

    /// The devices in the settings window: those in the menu, and the ones with settings that are away.
    /// A profile that was deleted or replaced by another one is no device, so its settings are left out.
    public func options() -> [DeviceOptions] {
        let shown = sessions.filter(\.isKnown).map { session in
            let detected = session.detectedName ?? session.profile?.name ?? ""
            let remindsAt = session.profile?.reportsCharging == true
                ? session.record.chargeReminderHours ?? session.defaultReminderHours : nil
            return DeviceOptions(
                id: session.id, name: session.record.name ?? detected, detectedName: detected,
                customName: session.record.customName ?? "", isConnected: session.isConnected,
                lowBatteryThreshold: session.state.lowBatteryThreshold, chargeReminderHours: remindsAt)
        } + controllers.map { controller in
            options(controller.id, detected: controller.name, isConnected: true,
                    hasLevel: controller.connection != .receiver)
        }
        let away = settings.devices.keys.filter { id in
            !shown.contains { $0.id == id } && !sessions.contains { $0.id == id }
                && ((settings.devices[id]!.hasChoices && DeviceKey.isKey(id)) || settings.pinnedDeviceID == id)
        }
        return shown + away.sorted().map { id in
            options(id, detected: settings.devices[id]!.learnedName ?? "Unknown device", isConnected: false,
                    hasLevel: !id.hasPrefix("receiver-"))
        }
    }

    private func options(_ id: String, detected: String, isConnected: Bool, hasLevel: Bool) -> DeviceOptions {
        let record = settings.devices[id] ?? .init()
        return DeviceOptions(
            id: id, name: record.name ?? detected, detectedName: detected, customName: record.customName ?? "",
            isConnected: isConnected,
            lowBatteryThreshold: hasLevel
                ? record.lowBatteryThreshold ?? BatteryState.defaultLowBatteryThreshold : nil,
            chargeReminderHours: nil)
    }

    // MARK: What to show

    /// The devices for the menu: connected ones and those seen before.
    /// With none, the first profile stands in, so the menu can say that nothing is connected.
    public func visible(at now: Date) -> [DeviceEntry] {
        let known = candidates(at: now).filter(\.isKnown)
        return (known.isEmpty ? Array(candidates(at: now).prefix(1)) : known).map(\.entry)
    }

    /// The device for the menu bar icon: the pinned one if it is in the menu, else the connected one
    /// with the lowest real level. Without one, a charging device, then the last known level.
    /// On a tie the first in the list wins.
    public func primary(at now: Date) -> DeviceEntry? {
        let all = candidates(at: now)
        if let pinned = all.first(where: { $0.isKnown && $0.entry.id == settings.pinnedDeviceID }) {
            return pinned.entry
        }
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
            let status = StatusText(controller: controller, customName: settings.devices[controller.id]?.name,
                                    updatedAt: controllersReadAt, now: now)
            return Candidate(entry: DeviceEntry(id: controller.id, status: status), isKnown: true, isConnected: true,
                             isCharging: isCharging, level: level, updatedAt: controllersReadAt)
        }
    }
}
