import Foundation

/// Battery state of one device. Applies events and quirks, and says what the UI shows.
///
/// Follows `reference/python/ajazz_battery.py`, except for the differences listed in CLAUDE.md.
/// It has no clock: the time is passed in with every input.
public struct BatteryState: Equatable, Sendable {
    public enum Input: Equatable, Sendable {
        /// A parsed message from the receiver.
        case message(DeviceEvent)
        case receiverPresent(Bool)
        /// The device itself appeared on, or left, a USB cable. Send it once at launch too,
        /// so a cable removed while the app was closed is noticed.
        case wiredPresent(Bool)
        /// A Bluetooth reading, or nil when the device leaves Bluetooth.
        case bluetoothLevel(Int?)
        /// Send regularly so the charge reminder can fire.
        case tick
    }

    public enum Notice: Equatable, Sendable {
        case lowBattery(percent: Int)
        case chargeReminder(since: Date)
        /// The device sent a charging status its profile does not know.
        case maybeFull
    }

    public enum Connection: Equatable, Sendable {
        case bluetooth, wireless, wirelessAsleep, wired, none
    }

    public struct Display: Equatable, Sendable {
        /// Nil when there is no level to show, including while charging with a fake level.
        public let level: Int?
        public let charging: Bool
        /// When charging started, or nil when not charging.
        public let chargingSince: Date?
        public let connection: Connection
        public let updatedAt: Date?
        public let dpi: Int?
        public let stage: Int?
    }

    /// The part worth keeping across app restarts.
    public struct Saved: Codable, Equatable, Sendable {
        var level: Int?
        var charging = false
        var onCable = false
        var chargeStart: Date?
        var reminded = false
        var warnedLow = false
        var skipFirstFull = false
        var updatedAt: Date?
        var dpi: Int?
        var stage: Int?

        public init() {}

        /// True if only the time of the last reading differs, so saving it can wait.
        public func isSameApartFromTime(as other: Saved) -> Bool {
            var copy = self
            copy.updatedAt = other.updatedAt
            return copy == other
        }
    }

    public static let defaultChargeReminderHours = 2.0
    public static let defaultLowBatteryThreshold = 20

    public let quirks: Set<Quirk>
    public var chargeReminderHours: Double
    /// A change applies at the next reading, even if the level is the same.
    public var lowBatteryThreshold: Int {
        didSet { if lowBatteryThreshold != oldValue { recheckLow = true } }
    }
    public private(set) var saved: Saved

    private var online: Bool?
    private var wired = false
    private var bluetoothLevel: Int?
    private var recheckLow = false

    public init(quirks: Set<Quirk> = [],
                chargeReminderHours: Double = Self.defaultChargeReminderHours,
                lowBatteryThreshold: Int = Self.defaultLowBatteryThreshold,
                saved: Saved = Saved()) {
        self.quirks = quirks
        self.chargeReminderHours = chargeReminderHours
        self.lowBatteryThreshold = lowBatteryThreshold
        self.saved = saved
    }

    public init(profile: Profile, saved: Saved = Saved()) {
        self.init(quirks: profile.connections.receiver?.quirks ?? [],
                  chargeReminderHours: profile.chargeReminderHours ?? Self.defaultChargeReminderHours,
                  saved: saved)
    }

    public var display: Display {
        let onBluetooth = bluetoothLevel != nil && !wired
        let charging = saved.charging && !onBluetooth
        let level: Int?
        if onBluetooth {
            level = bluetoothLevel
        } else if charging ? quirks.contains(.chargingReportsFull) : saved.skipFirstFull {
            level = nil
        } else {
            level = saved.level
        }
        return Display(level: level, charging: charging,
                       chargingSince: charging ? saved.chargeStart : nil, connection: connection,
                       updatedAt: saved.updatedAt, dpi: saved.dpi, stage: saved.stage)
    }

    private var connection: Connection {
        if wired { return .wired }
        if bluetoothLevel != nil { return .bluetooth }
        switch online {
        case true?: return .wireless
        case false?: return .wirelessAsleep
        case nil: return .none
        }
    }

    /// Applies one input and returns the notifications to show, if any.
    public mutating func apply(_ input: Input, at now: Date) -> [Notice] {
        switch input {
        case .message(.battery(let percent, let charging, let online)):
            self.online = online
            if !online && quirks.contains(.offlineRepeatsLastValues) { return [] }
            guard let percent else { return [] }
            return applyReading(percent, charging: charging, at: now)

        case .message(.unknownCharging(let online)):
            // The level may be as fake as while charging, so nothing else changes.
            self.online = online
            if !online && quirks.contains(.offlineRepeatsLastValues) { return [] }
            saved.updatedAt = now
            guard !saved.reminded else { return [] }
            saved.reminded = true
            return [.maybeFull]

        case .message(.dpi(let dpi, let stage)):
            saved.dpi = dpi
            saved.stage = stage
            return []

        case .message(.unknown):
            return []

        case .receiverPresent(let present):
            if !present { online = nil }
            return []

        case .wiredPresent(let present):
            guard present != wired || (saved.onCable && !present) else { return [] }
            wired = present
            saved.onCable = present
            if present {
                startCharging(at: now)
            } else {
                saved.charging = false
                // Wait for a real wireless reading.
                saved.skipFirstFull = quirks.contains(.ignoreFirstFullAfterUnplug)
            }
            return []

        case .bluetoothLevel(let level):
            return applyBluetooth(level, at: now)

        case .tick:
            guard saved.charging, !saved.reminded, let start = saved.chargeStart,
                  now.timeIntervalSince(start) >= chargeReminderHours * 3600
            else { return [] }
            saved.reminded = true
            return [.chargeReminder(since: start)]
        }
    }

    private mutating func applyReading(_ percent: Int, charging: Bool, at now: Date) -> [Notice] {
        saved.updatedAt = now
        if charging {
            startCharging(at: now)
            if !quirks.contains(.chargingReportsFull) { saved.level = percent }
            return []
        }
        if saved.charging && quirks.contains(.ignoreFirstFullAfterUnplug) { saved.skipFirstFull = true }
        saved.charging = false
        let leftover = saved.skipFirstFull && percent == 100
        saved.skipFirstFull = false
        if leftover { return [] }
        saved.level = percent
        return lowBatteryCheck(percent)
    }

    private mutating func applyBluetooth(_ level: Int?, at now: Date) -> [Notice] {
        guard let level else {
            bluetoothLevel = nil
            return []
        }
        guard (0...100).contains(level) else { return [] }
        saved.updatedAt = now
        guard level != bluetoothLevel else { return recheckLow ? lowBatteryCheck(level) : [] }
        bluetoothLevel = level
        saved.level = level
        saved.skipFirstFull = false
        if !wired { saved.charging = false }
        return lowBatteryCheck(level)
    }

    /// Does nothing if already charging, so the start time and reminder are kept.
    private mutating func startCharging(at now: Date) {
        guard !saved.charging else { return }
        saved.charging = true
        saved.chargeStart = now
        saved.reminded = false
        saved.level = nil
    }

    /// Warns once, then again only after the level has been above the threshold.
    private mutating func lowBatteryCheck(_ percent: Int) -> [Notice] {
        recheckLow = false
        guard percent <= lowBatteryThreshold else {
            saved.warnedLow = false
            return []
        }
        guard !saved.warnedLow else { return [] }
        saved.warnedLow = true
        return [.lowBattery(percent: percent)]
    }
}
