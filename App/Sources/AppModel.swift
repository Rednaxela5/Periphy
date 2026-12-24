import Foundation
import os
import PeriphyCore

/// Holds the supported devices, keeps their state on disk and publishes what the menu bar item shows.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var status: StatusText
    /// True while macOS refuses to let the app read a dongle.
    @Published private(set) var accessDenied = false

    let log: ReportLog

    /// Shown instead of the real device while set. The real one keeps being read and saved.
    var demo: ((Date) -> StatusText)? {
        didSet { refresh() }
    }

    private let store: StateStore
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "model")
    private var sessions: [DeviceSession]
    private var hid: HIDService?
    private var timer: Timer?

    init(profiles: [Profile], store: StateStore, log: ReportLog) {
        self.store = store
        self.log = log
        sessions = profiles.map { DeviceSession(profile: $0, saved: store.load(profileID: $0.id) ?? .init()) }
        status = Self.status(of: sessions, at: Date())
    }

    /// The model used by the app: bundled profiles and the user's Library folders.
    static func standard() -> AppModel {
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "profiles")
        var profiles: [Profile] = []
        do {
            let folder = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("profiles")
            let result = try ProfileLoader().load(folder: folder)
            profiles = result.profiles
            for error in result.errors { logger.error("Skipped \(error.description, privacy: .public)") }
        } catch {
            logger.error("No profiles: \(error.localizedDescription, privacy: .public)")
        }
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        return AppModel(profiles: profiles,
                        store: StateStore(folder: library.appendingPathComponent("Application Support/Periphy")),
                        log: ReportLog(folder: library.appendingPathComponent("Logs/Periphy")))
    }

    func start() {
        let hid = HIDService(profiles: sessions.map(\.profile)) { [weak self] in self?.handle($0) }
        self.hid = hid
        hid.start()

        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Common modes keep the timer running while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func handle(_ event: HIDService.Event) {
        let now = Date()
        switch event {
        case .presence(let id, let connection, let present):
            update(id) { $0.setPresent(connection, present, at: now) }
        case .report(let id, let bytes):
            do {
                try log.append(source: "dongle", bytes: bytes, at: now)
            } catch {
                logger.error("Could not write the report log: \(error.localizedDescription, privacy: .public)")
            }
            update(id) { $0.receive(bytes, at: now) }
        case .accessDenied(let denied):
            accessDenied = denied
        }
        refresh()
    }

    private func tick() {
        let now = Date()
        for session in sessions { update(session.profile.id) { $0.tick(at: now) } }
        refresh()
    }

    /// Changes one device and saves it if there is something new to keep.
    private func update(_ id: String, _ change: (inout DeviceSession) -> [BatteryState.Notice]) {
        guard let index = sessions.firstIndex(where: { $0.profile.id == id }) else { return }
        let before = sessions[index].state.saved
        // The returned notices become notifications in a later version.
        _ = change(&sessions[index])
        let after = sessions[index].state.saved
        guard after != before else { return }
        do {
            try store.save(after, profileID: id)
        } catch {
            logger.error("Could not save the state: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func refresh() {
        let now = Date()
        let new = demo?(now) ?? Self.status(of: sessions, at: now)
        if new != status { status = new }
    }

    private static func status(of sessions: [DeviceSession], at now: Date) -> StatusText {
        DeviceSession.current(of: sessions)?.status(at: now)
            ?? StatusText(display: BatteryState().display, device: nil, donglePresent: false, now: now)
    }
}
