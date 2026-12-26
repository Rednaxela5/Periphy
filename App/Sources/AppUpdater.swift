import AppKit
import Combine
import os
import Sparkle

/// Updates the app with Sparkle. New device profiles come through `UpdateService` instead.
@MainActor
final class AppUpdater: NSObject, ObservableObject {
    /// An update found in the background. The menu shows it, so no window takes the focus.
    @Published private(set) var foundVersion: String?
    @Published private(set) var canCheck = false
    @Published var checksAutomatically = false {
        didSet {
            guard let updater, updater.automaticallyChecksForUpdates != checksAutomatically else { return }
            updater.automaticallyChecksForUpdates = checksAutomatically
        }
    }

    private var updater: SPUUpdater?
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "updates")

    /// Debug builds stay as they are, and without the project's key no update could be trusted.
    let isAvailable: Bool = {
        #if DEBUG
        return false
        #else
        return !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
        #endif
    }()

    /// Sparkle asks at the second launch whether to check on its own.
    func start() {
        guard isAvailable, updater == nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                 userDriver: UpdateWindows(hostBundle: .main, delegate: self), delegate: nil)
        do {
            try updater.start()
        } catch {
            logger.error("Updates are off: \(error.localizedDescription, privacy: .public)")
            return
        }
        self.updater = updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        // Also changes when the user answers Sparkle's question.
        updater.publisher(for: \.automaticallyChecksForUpdates).removeDuplicates().assign(to: &$checksAutomatically)
    }

    /// Looks for an update now, or shows the one that was found.
    func check() {
        NSApp.activate(ignoringOtherApps: true)
        updater?.checkForUpdates()
    }
}

extension AppUpdater: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                                          andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                               state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        MainActor.assumeIsolated { foundVersion = version }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { foundVersion = nil }
    }
}

/// Sparkle's own windows, but with Periphy's centered message when there is no update to show.
private final class UpdateWindows: SPUStandardUserDriver {
    private var isInstalling = false

    override func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        tell(error.localizedDescription, error, then: acknowledgement)
    }

    override func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        tell(isInstalling ? "Could not update Periphy" : "Could not check for updates", error, then: acknowledgement)
    }

    override func showDownloadInitiated(cancellation: @escaping () -> Void) {
        isInstalling = true
        super.showDownloadInitiated(cancellation: cancellation)
    }

    override func dismissUpdateInstallation() {
        isInstalling = false
        super.dismissUpdateInstallation()
    }

    private func tell(_ title: String, _ error: any Error, then acknowledgement: @escaping () -> Void) {
        // Closes "Checking for updates…" and the progress.
        dismissUpdateInstallation()
        let suggestion = (error as NSError).localizedRecoverySuggestion
        // Not on the main queue, or Bluetooth would wait until the window is closed.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                Message.show(title, suggestion ?? error.localizedDescription)
                acknowledgement()
            }
        }
    }
}
