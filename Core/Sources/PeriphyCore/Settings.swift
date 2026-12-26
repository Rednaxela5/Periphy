import Foundation

/// Stable names for the ways a device can appear. They may hold a serial number, so they are
/// stored only on this Mac and must never be logged.
public enum DeviceKey {
    public static func bluetooth(_ peripheralID: String) -> String { "bluetooth-\(peripheralID)" }

    /// The device itself on a cable. The location changes with the USB port, a serial number does not.
    public static func usb(vendorID: Int, productID: Int, serial: String?, locationID: Int?) -> String {
        let ids = "usb-" + hexPair(vendorID, productID)
        if let serial = clean(serial) { return "\(ids)-serial-\(serial)" }
        return locationID.map { "\(ids)-location-\(String($0, radix: 16))" } ?? ids
    }

    /// A dongle. Its serial number is often the same on every dongle, so only the location counts.
    public static func receiver(vendorID: Int, productID: Int, locationID: Int?) -> String {
        let ids = "receiver-" + hexPair(vendorID, productID)
        return locationID.map { "\(ids)-location-\(String($0, radix: 16))" } ?? ids
    }

    /// A game controller. Without a serial number, controllers with the same name cannot be told apart.
    static func controller(name: String, category: String, serial: String?) -> String {
        clean(serial).map { "controller-serial-\($0)" } ?? "controller-\(name)-\(category)"
    }

    /// Whether an ID is one of these keys. The IDs of profiles are not.
    static func isKey(_ id: String) -> Bool {
        ["bluetooth-", "usb-", "receiver-", "controller-"].contains(where: id.hasPrefix)
    }

    private static func hexPair(_ vendorID: Int, _ productID: Int) -> String {
        [vendorID, productID].map { formatHex($0, digits: 4).dropFirst(2) }.joined(separator: "-")
    }

    private static func clean(_ serial: String?) -> String? {
        let text = serial?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) ?? ""
        return text.isEmpty ? nil : text
    }
}

/// What is remembered about one device, and what the user chose for it.
public struct DeviceRecord: Codable, Equatable, Sendable {
    /// Every `DeviceKey` seen for this device.
    public var keys: [String] = []
    /// True for a second device of a kind, which must not join the profile's own device.
    public var isSeparate = false
    /// The names it reported over the cable and over Bluetooth.
    public var wiredName: String?
    public var bluetoothName: String?

    /// As typed. Use `name` to read it.
    public var customName: String?
    public var lowBatteryThreshold: Int?
    public var chargeReminderHours: Double?

    enum CodingKeys: String, CodingKey {
        case keys, isSeparate, wiredName, bluetoothName, customName, lowBatteryThreshold, chargeReminderHours
    }

    public init() {}

    /// Missing values get their defaults, so older files keep working.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keys = try c.decodeIfPresent([String].self, forKey: .keys) ?? []
        isSeparate = try c.decodeIfPresent(Bool.self, forKey: .isSeparate) ?? false
        wiredName = try c.decodeIfPresent(String.self, forKey: .wiredName)
        bluetoothName = try c.decodeIfPresent(String.self, forKey: .bluetoothName)
        customName = try c.decodeIfPresent(String.self, forKey: .customName)
        lowBatteryThreshold = try c.decodeIfPresent(Int.self, forKey: .lowBatteryThreshold)
            .map { min(max($0, AppSettings.thresholds.lowerBound), AppSettings.thresholds.upperBound) }
        chargeReminderHours = try c.decodeIfPresent(Double.self, forKey: .chargeReminderHours)
            .map { min(max($0, AppSettings.reminderHours.lowerBound), AppSettings.reminderHours.upperBound) }
    }

    /// The name the user chose. Nil if it is blank.
    var name: String? {
        let text = customName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// The name to show while the connection in use has none, or only a dongle's.
    var learnedName: String? { wiredName ?? bluetoothName }

    var hasChoices: Bool { name != nil || lowBatteryThreshold != nil || chargeReminderHours != nil }
}

/// Everything in the settings file.
public struct AppSettings: Codable, Equatable, Sendable {
    public static let thresholds = 5...95
    public static let reminderHours = 0.5...24.0

    /// The values offered in the settings. One that is set but not in the list, such as a profile's
    /// own reminder time, is added.
    public static func thresholdChoices(including current: Int) -> [Int] {
        Set([5, 10, 15, 20, 25, 30, 40, 50, 60, 70, 80, 90, current]).sorted()
    }

    public static func reminderChoices(including current: Double) -> [Double] {
        Set([0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10, 12, 24, current]).sorted()
    }

    /// Whether the level is shown next to the ring in the menu bar.
    public var showsText = true
    /// The device in the menu bar. Nil means automatic.
    public var pinnedDeviceID: String?
    /// By device ID: the profile ID, or the device's own key.
    public var devices: [String: DeviceRecord] = [:]
    /// Which profile to use where a learned one and a built-in one are for the same device.
    /// By the ID of the learned profile.
    public var profileChoices: [String: ProfileSource] = [:]

    enum CodingKeys: String, CodingKey { case showsText, pinnedDeviceID, devices, profileChoices }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showsText = try c.decodeIfPresent(Bool.self, forKey: .showsText) ?? true
        pinnedDeviceID = try c.decodeIfPresent(String.self, forKey: .pinnedDeviceID)
        devices = try c.decodeIfPresent([String: DeviceRecord].self, forKey: .devices) ?? [:]
        profileChoices = try c.decodeIfPresent([String: ProfileSource].self, forKey: .profileChoices) ?? [:]
    }
}

/// Keeps the settings in one JSON file.
public struct SettingsStore: Sendable {
    public let file: URL

    public init(folder: URL) {
        file = folder.appendingPathComponent("settings.json")
    }

    /// The defaults if there is no file. A damaged file is renamed, so it is not overwritten.
    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: file) else { return AppSettings() }
        if let settings = try? JSONDecoder().decode(AppSettings.self, from: data) { return settings }
        let aside = file.deletingLastPathComponent().appendingPathComponent("settings-damaged.json")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: file, to: aside)
        return AppSettings()
    }

    public func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: file, options: .atomic)
    }
}
