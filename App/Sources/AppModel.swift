import AppKit
import Combine
import Foundation
import os
import PeriphyCore

/// What the menu bar item shows.
struct MenuStatus: Equatable {
    /// The device in the menu bar.
    var primary: StatusText
    /// Every device in the menu.
    var devices: [DeviceEntry]
    /// Whether the level is shown next to the ring.
    var showsText = true
}

/// Holds the devices, keeps their state on disk and publishes what the menu bar item shows.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var status: MenuStatus
    /// True while macOS refuses to let the app read a dongle.
    @Published private(set) var inputMonitoringDenied = false
    @Published private(set) var bluetoothDenied = false
    @Published private(set) var settings: AppSettings
    /// The devices in the settings window.
    @Published private(set) var options: [DeviceOptions]

    /// Low batteries and charge reminders, for the notifications.
    let notices = PassthroughSubject<DeviceNotice, Never>()

    let log: ReportLog

    /// Shown instead of the real devices while set. The real ones keep being read and saved.
    var demo: ((Date) -> MenuStatus)? {
        didSet { refresh() }
    }

    /// Bluetooth levels can arrive every few seconds. An unchanged one is saved this often.
    private static let saveSeconds: TimeInterval = 60

    private let profiles: [Profile]
    private let store: StateStore
    private let settingsStore: SettingsStore
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "model")
    private var list: DeviceList
    private var onDisk: [String: (saved: BatteryState.Saved, date: Date)] = [:]
    private var hid: HIDService?
    private var bluetooth: BluetoothService?
    private var controllers: ControllerService?
    private var timer: Timer?

    init(profiles: [Profile], store: StateStore, settingsStore: SettingsStore, log: ReportLog) {
        self.profiles = profiles
        self.store = store
        self.settingsStore = settingsStore
        self.log = log
        let now = Date()
        let list = DeviceList(profiles: profiles, settings: settingsStore.load()) { store.load(profileID: $0) }
        self.list = list
        settings = list.settings
        options = list.options()
        status = Self.status(of: list, at: now)
        for session in list.sessions { onDisk[session.id] = (session.state.saved, now) }
    }

    nonisolated static func bundledProfiles() -> [Profile] {
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "profiles")
        do {
            let folder = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("profiles")
            let result = try ProfileLoader().load(folder: folder)
            for error in result.errors { logger.error("Skipped \(error.description, privacy: .public)") }
            return result.profiles
        } catch {
            logger.error("No profiles: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// The model used by the app: bundled profiles and the user's Library folders.
    static func standard() -> AppModel {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let folder = library.appendingPathComponent("Application Support/Periphy")
        return AppModel(profiles: bundledProfiles(), store: StateStore(folder: folder),
                        settingsStore: SettingsStore(folder: folder),
                        log: ReportLog(folder: library.appendingPathComponent("Logs/Periphy")))
    }

    func start() {
        let hid = HIDService(profiles: profiles) { [weak self] in self?.handle($0) }
        self.hid = hid
        hid.start()
        let bluetooth = BluetoothService { [weak self] in self?.handle($0) }
        self.bluetooth = bluetooth
        bluetooth.start()
        let controllers = ControllerService { [weak self] in self?.handle(readings: $0, gamepads: $1) }
        self.controllers = controllers
        controllers.start()

        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Common modes keep the timer running while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Call before the app quits.
    func stop() {
        save(at: Date(), everything: true)
    }

    func handle(_ event: HIDService.Event) {
        let now = Date()
        switch event {
        case .presence(let id, let connection, let device):
            send(list.usb(id, connection, device, at: now))
        case .report(let id, let bytes):
            do {
                try log.append(source: "dongle", bytes: bytes, at: now)
            } catch {
                logger.error("Could not write the report log: \(error.localizedDescription, privacy: .public)")
            }
            send(list.update(id) { $0.receive(bytes, at: now) })
        case .accessDenied(let denied):
            inputMonitoringDenied = denied
        }
        save(at: now)
        refresh()
    }

    func handle(_ event: BluetoothService.Event) {
        let now = Date()
        switch event {
        case .reading(let reading):
            send(list.bluetooth(reading, at: now))
        case .gone(let peripheralID):
            list.bluetoothGone(peripheralID: peripheralID, at: now)
        case .accessDenied(let denied):
            bluetoothDenied = denied
        }
        save(at: now)
        refresh()
    }

    private func handle(readings: [ControllerReading], gamepads: [Gamepad]) {
        send(list.setControllers(readings: readings, gamepads: gamepads, at: Date()))
        refresh()
    }

    private func tick() {
        let now = Date()
        for session in list.sessions { send(list.update(session.id) { $0.tick(at: now) }) }
        save(at: now)
        refresh()
    }

    private func send(_ new: [DeviceNotice]) {
        for notice in new {
            if case .lowBattery(let percent) = notice.notice {
                logger.notice("Low battery: \(notice.name) at \(percent)%")
            }
            notices.send(notice)
        }
    }

    // MARK: Settings

    func setShowsText(_ shows: Bool) { change { $0.setShowsText(shows) } }
    func pin(_ id: String?) { change { $0.pin(id) } }
    func rename(_ id: String, to name: String) { change { $0.rename(id, to: name) } }
    func setLowBatteryThreshold(_ id: String, _ percent: Int) { change { $0.setLowBatteryThreshold(id, percent) } }
    func setChargeReminderHours(_ id: String, _ hours: Double) { change { $0.setChargeReminderHours(id, hours) } }

    private func change(_ change: (inout DeviceList) -> Void) {
        change(&list)
        refresh()
    }

    /// There is no log until the first report arrives.
    var hasReportLog: Bool { FileManager.default.fileExists(atPath: log.file.path) }

    func openReportLog() {
        NSWorkspace.shared.open(log.file)
    }

    /// Saves the devices with a profile that changed. If only the time of the last reading is new,
    /// that waits until the previous save is a minute old.
    private func save(at now: Date, everything: Bool = false) {
        for session in list.sessions where session.profile != nil {
            let saved = session.state.saved
            if let last = onDisk[session.id] {
                if saved == last.saved { continue }
                let age = now.timeIntervalSince(last.date)
                if !everything, saved.isSameApartFromTime(as: last.saved), (0..<Self.saveSeconds).contains(age) { continue }
            }
            do {
                try store.save(saved, profileID: session.id)
            } catch {
                logger.error("Could not save the state: \(error.localizedDescription, privacy: .public)")
            }
            // Also after an error, so a full disk is not tried again every two seconds.
            onDisk[session.id] = (saved, now)
        }
    }

    private func refresh() {
        if settings != list.settings {
            settings = list.settings
            do {
                try settingsStore.save(settings)
            } catch {
                logger.error("Could not save the settings: \(error.localizedDescription, privacy: .public)")
            }
        }
        let newOptions = list.options()
        if newOptions != options { options = newOptions }

        let now = Date()
        var new = demo?(now) ?? Self.status(of: list, at: now)
        new.showsText = settings.showsText
        if new != status { status = new }
    }

    private static func status(of list: DeviceList, at now: Date) -> MenuStatus {
        let empty = StatusText(display: BatteryState().display, device: nil, donglePresent: false, now: now)
        let devices = list.visible(at: now)
        return MenuStatus(primary: list.primary(at: now)?.status ?? empty,
                          devices: devices.isEmpty ? [DeviceEntry(id: "none", status: empty)] : devices,
                          showsText: list.settings.showsText)
    }
}
