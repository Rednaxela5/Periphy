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
    /// Receivers on USB that no profile fits and the tutorial can listen to.
    @Published private(set) var unknownReceivers: [UnknownReceiver] = []
    /// Devices with a learned and a built-in profile.
    @Published private(set) var conflicts: [ProfileConflict]
    /// Those where the user has not chosen one yet.
    @Published private(set) var undecided: [ProfileConflict]
    /// The user's own profiles, in use or not.
    @Published private(set) var ownProfiles: [Profile]
    /// What the connected Bluetooth devices report, by peripheral ID.
    @Published private(set) var bluetoothReadings: [String: BluetoothReading] = [:]

    /// Low batteries and charge reminders, for the notifications.
    let notices = PassthroughSubject<DeviceNotice, Never>()

    let log: ReportLog
    let watcher = USBWatcher()
    let userProfiles: UserProfileStore
    let downloads: DownloadedProfileStore

    /// Shown instead of the real devices while set. The real ones keep being read and saved.
    var demo: ((Date) -> MenuStatus)? {
        didSet { refresh() }
    }

    /// Bluetooth levels can arrive every few seconds. An unchanged one is saved this often.
    private static let saveSeconds: TimeInterval = 60

    private let bundled: [Profile]
    private var library: ProfileLibrary
    /// The profiles in use.
    private var profiles: [Profile]
    private let store: StateStore
    private let settingsStore: SettingsStore
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "model")
    private var list: DeviceList
    private var onDisk: [String: (saved: BatteryState.Saved, date: Date)] = [:]
    private var hid: HIDService?
    private var bluetooth: BluetoothService?
    private var controllers: ControllerService?
    private var timer: Timer?
    private var receiverSubscription: AnyCancellable?

    init(bundled: [Profile], userProfiles: UserProfileStore, downloads: DownloadedProfileStore, store: StateStore,
         settingsStore: SettingsStore, log: ReportLog) {
        self.bundled = bundled
        self.userProfiles = userProfiles
        self.downloads = downloads
        self.store = store
        self.settingsStore = settingsStore
        self.log = log
        let now = Date()
        let library = ProfileLibrary(bundled: bundled, downloaded: downloads.load(), user: Self.load(userProfiles))
        let saved = settingsStore.load()
        let profiles = library.active(choices: saved.profileChoices)
        let list = DeviceList(profiles: profiles, settings: saved) { store.load(profileID: $0) }
        self.library = library
        self.profiles = profiles
        self.list = list
        conflicts = library.conflicts
        ownProfiles = library.user
        undecided = library.undecided(choices: saved.profileChoices)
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

    private nonisolated static func load(_ store: UserProfileStore) -> [Profile] {
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "profiles")
        do {
            let result = try store.load()
            for error in result.errors { logger.error("Skipped a user profile: \(error.description, privacy: .public)") }
            return result.profiles
        } catch {
            logger.error("No user profiles: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// The model used by the app: bundled profiles and the user's Library folders.
    static func standard() -> AppModel {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let folder = library.appendingPathComponent("Application Support/Periphy")
        return AppModel(bundled: bundledProfiles(),
                        userProfiles: UserProfileStore(folder: folder.appendingPathComponent("profiles")),
                        downloads: DownloadedProfileStore(folder: folder.appendingPathComponent("downloaded-profiles")),
                        store: StateStore(folder: folder),
                        settingsStore: SettingsStore(folder: folder),
                        log: ReportLog(folder: library.appendingPathComponent("Logs/Periphy")))
    }

    func start() {
        startHID()
        let bluetooth = BluetoothService { [weak self] in self?.handle($0) }
        self.bluetooth = bluetooth
        bluetooth.start()
        let controllers = ControllerService { [weak self] in self?.handle(readings: $0, gamepads: $1) }
        self.controllers = controllers
        controllers.start()
        receiverSubscription = watcher.$interfaces.sink { [weak self] in self?.updateReceivers($0) }
        watcher.start()

        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Common modes keep the timer running while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func startHID() {
        hid?.stop()
        let hid = HIDService(profiles: profiles) { [weak self] in self?.handle($0) }
        self.hid = hid
        hid.start()
    }

    private func updateReceivers(_ interfaces: [USBInterface]) {
        let new = UnknownReceiver.find(in: interfaces, profiles: profiles)
        if new != unknownReceivers { unknownReceivers = new }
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
            bluetoothReadings[reading.peripheralID] = reading
            send(list.bluetooth(reading, at: now))
        case .gone(let peripheralID):
            bluetoothReadings[peripheralID] = nil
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

    // MARK: Profiles

    /// Downloaded and built-in profiles.
    var officialProfiles: [Profile] { library.official }

    /// The user's other profiles for the same device. Only one can stay.
    func rivals(of profile: Profile) -> [Profile] {
        Self.load(userProfiles).filter { $0.isForSameDevice(as: profile) }
    }

    func status(of id: String) -> StatusText? { status.devices.first { $0.id == id }?.status }

    /// Saves a profile from the tutorial and uses it right away. Its rivals go to the Trash.
    /// The recording is read with the new profile, so the level is there before the next message.
    func save(_ learned: LearnedProfile, recording: [LearnMessage]) throws -> Profile {
        let (profile, data) = try learned.make()
        for rival in rivals(of: profile) {
            try FileManager.default.trashItem(at: userProfiles.file(for: rival.id), resultingItemURL: nil)
        }
        try userProfiles.save(data, id: profile.id)
        #if DEBUG
        hidden.remove("user:" + profile.id)
        #endif
        list.chooseProfile(nil, forLearned: profile.id)
        list.learned(profile.id, name: profile.name, wiredName: learned.cable?.product, bluetoothName: learned.bluetoothName)
        logger.info("Learned \(profile.id, privacy: .public)")
        let interface = learned.analysis.battery?.group.interface
        reloadProfiles { [self] in
            for message in recording where message.interface == interface {
                send(list.update(profile.id) { $0.receive(message.bytes, at: message.date) })
            }
        }
        return profile
    }

    func choose(_ source: ProfileSource, for conflict: ProfileConflict) {
        guard list.settings.profileChoices[conflict.id] != source else { return }
        list.chooseProfile(source, forLearned: conflict.id)
        reloadProfiles()
    }

    /// Reads the downloaded and the user's profiles again and starts listening with what is in use now.
    /// `prepare` runs before the devices report themselves again, so what is connected now wins.
    func reloadProfiles(prepare: () -> Void = {}) {
        let now = Date()
        save(at: now, everything: true)
        var bundled = bundled, downloaded = downloads.load(), user = Self.load(userProfiles)
        #if DEBUG
        bundled.removeAll { hidden.contains("bundled:" + $0.id) }
        downloaded.removeAll { hidden.contains("downloaded:" + $0.id) }
        user.removeAll { hidden.contains("user:" + $0.id) }
        #endif
        library = ProfileLibrary(bundled: bundled, downloaded: downloaded, user: user)
        profiles = library.active(choices: list.settings.profileChoices)
        list = list.reloaded(profiles: profiles) { [store] in store.load(profileID: $0) }
        for session in list.sessions where onDisk[session.id] == nil { onDisk[session.id] = (session.state.saved, now) }
        conflicts = library.conflicts
        ownProfiles = library.user
        undecided = library.undecided(choices: list.settings.profileChoices)
        prepare()

        // The new list knows no connections, so everything has to be reported again.
        startHID()
        bluetooth?.republish()
        controllers?.refresh()
        updateReceivers(watcher.interfaces)
        refresh()
    }

    #if DEBUG
    /// Profiles that count as missing, for trying the tutorial with a device that has one.
    private var hidden: Set<String> = []

    /// Leaves out the profiles that are there now. One learned after this is used.
    func pretendUnknown(_ on: Bool, vendorID: Int, productID: Int) {
        func ids(_ source: String, _ profiles: [Profile]) -> [String] {
            profiles.filter { profile in
                let match = profile.connections.receiver?.match
                return match?.vendorID == vendorID && match?.productID == productID
            }.map { "\(source):\($0.id)" }
        }
        hidden = on ? Set(ids("bundled", bundled) + ids("downloaded", downloads.load()) + ids("user", Self.load(userProfiles))) : []
        reloadProfiles()
    }
    #endif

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
