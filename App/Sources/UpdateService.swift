import AppKit
import os
import PeriphyCore

/// Where the project lives. Change it here if the repository moves.
enum Project {
    static let repository = "Rednaxela5/Periphy"
    static let email = "alexandersporlares@gmail.com"
    static let page = URL(string: "https://github.com/\(repository)")!
    static let donations = URL(string: "https://github.com/sponsors/Rednaxela5")!
    static let profiles = URL(string: "https://raw.githubusercontent.com/\(repository)/main/profiles/")!
}

/// Downloads new and changed profiles once a day, and when the user asks.
/// It only gets files. Nothing about this Mac or its devices is sent.
@MainActor
final class UpdateService: ObservableObject {
    @Published private(set) var isChecking = false

    private static let scheduleKey = "profileUpdates"
    /// How often to see whether a check is due.
    private static let tickSeconds: TimeInterval = 600
    /// Leaves the launch, and the network after waking up, some time.
    private static let firstSeconds: TimeInterval = 10

    private let updater: ProfileUpdater
    private let onChange: () -> Void
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "updates")
    private var timer: Timer?

    init(store: DownloadedProfileStore, source: URL = Project.profiles, defaults: UserDefaults = .standard,
         onChange: @escaping () -> Void) {
        updater = ProfileUpdater(store: store) { try await Self.fetch(source.appendingPathComponent($0), maxBytes: $1) }
        self.defaults = defaults
        self.onChange = onChange
    }

    func start() {
        let timer = Timer(timeInterval: Self.tickSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        timer.fireDate = Date().addingTimeInterval(Self.firstSeconds)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private var schedule: UpdateSchedule {
        get {
            defaults.data(forKey: Self.scheduleKey).flatMap { try? JSONDecoder().decode(UpdateSchedule.self, from: $0) } ?? .init()
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.scheduleKey) }
    }

    private func checkIfDue() {
        guard schedule.isDue(at: Date(), appVersion: AppVersion.app) else { return }
        Task { _ = try? await check() }
    }

    /// Nil if a check is already running.
    @discardableResult
    func check() async throws -> ProfileUpdater.Report? {
        guard !isChecking else { return nil }
        isChecking = true
        defer { isChecking = false }
        schedule.lastAttempt = Date()
        do {
            let report = try await updater.update()
            // A failed profile is tried again in an hour, not tomorrow.
            if report.failed.isEmpty {
                schedule.lastSuccess = Date()
                schedule.appVersion = AppVersion.app
            }
            logger.info("Profiles: \(report.added.count) new, \(report.updated.count) changed, \(report.removed.count) removed, \(report.needNewerApp.count) for a newer app, \(report.failed.count) failed")
            if report.changesProfiles { onChange() }
            return report
        } catch {
            logger.info("No profile list: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    // MARK: Download

    private enum Problem: LocalizedError {
        case status(Int), tooLarge

        var errorDescription: String? {
            switch self {
            case .status(404): return "The list of profiles is not published yet."
            case .status(let code): return "The server answered with error \(code)."
            case .tooLarge: return "The file is too large."
            }
        }
    }

    /// Stops at the limit, whatever the server says about the size.
    private nonisolated static func fetch(_ url: URL, maxBytes: Int) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpAdditionalHeaders = ["User-Agent": "Periphy"]
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            bytes.task.cancel()
            throw Problem.status(status)
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > maxBytes {
                bytes.task.cancel()
                throw Problem.tooLarge
            }
        }
        return data
    }

    // MARK: Asked by the user

    /// Checks now and says what came out of it.
    func checkAndTell() {
        Task {
            let title: String, text: String
            do {
                guard let report = try await check() else { return }
                (title, text) = Self.describe(report)
            } catch {
                title = "Could not check for new devices"
                text = "\(error.localizedDescription) Periphy keeps using the profiles it has."
            }
            // An alert opened in a task would hold up Bluetooth, which waits for the main queue.
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    let alert = NSAlert()
                    alert.messageText = title
                    alert.informativeText = text
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
            }
        }
    }

    static func describe(_ report: ProfileUpdater.Report) -> (title: String, text: String) {
        func count(_ ids: [String], _ one: String, _ many: String) -> String? {
            ids.isEmpty ? nil : ids.count == 1 ? "1 \(one)" : "\(ids.count) \(many)"
        }
        let lines = [count(report.added, "new device profile", "new device profiles"),
                     count(report.updated, "updated profile", "updated profiles"),
                     count(report.removed, "withdrawn profile", "withdrawn profiles")].compactMap { $0 }
        let problems = [count(report.needNewerApp, "profile needs a newer version of Periphy", "profiles need a newer version of Periphy"),
                        count(report.failed, "profile could not be downloaded and will be tried again",
                              "profiles could not be downloaded and will be tried again")].compactMap { $0 }
        let title = report.changesProfiles ? "Device profiles updated" : problems.isEmpty ? "No new devices" : "Nothing new could be added"
        let text = (lines + problems).map { $0 + "." }.joined(separator: "\n")
        return (title, text.isEmpty ? "Periphy already has every published profile." : text)
    }
}

/// The files are served directly, so a redirect to another place is not followed.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum AppVersion {
    static var app: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown" }

    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown" }

    /// Such as "26.1".
    static var system: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
    }
}
