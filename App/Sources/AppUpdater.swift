import AppKit
import Combine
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

    private var controller: SPUStandardUpdaterController?
    private var updater: SPUUpdater? { controller?.updater }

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
        guard isAvailable, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        // Also changes when the user answers Sparkle's question.
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).removeDuplicates().assign(to: &$checksAutomatically)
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
