import AppKit
import Combine
import PeriphyCore

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Kept here because `NSApplication` does not retain its delegate.
    private static let shared = AppDelegate()

    private let model = AppModel.standard()
    private let notifications = NotificationService()
    private var settings: SettingsWindow?
    private var learn: LearnWindow?
    private var updates: UpdateService?
    private let appUpdater = AppUpdater()
    private let about = AboutWindow()
    private var statusItem: StatusItemController?
    private var subscriptions: Set<AnyCancellable> = []
    private var isAsking = false

    static func main() {
        NSApplication.shared.delegate = shared
        NSApplication.shared.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let shareWindow = ShareWindow(app: model)
        let share: (Profile) -> Void = { shareWindow.show($0) }
        settings = SettingsWindow(model: model, notifications: notifications, updater: appUpdater, share: share)
        let learn = LearnWindow(app: model, share: share)
        let updates = UpdateService(store: model.downloads) { [model] in model.reloadProfiles() }
        self.updates = updates
        self.learn = learn
        statusItem = StatusItemController(model: model, updates: updates, appUpdater: appUpdater, aboutItem: aboutItem(),
                                          settingsItem: settingsItem()) { learn.show($0) }
        NSApp.mainMenu = SettingsWindow.mainMenu(settings: settingsItem())
        model.notices.sink { [weak self] in self?.notifications.show($0) }.store(in: &subscriptions)
        model.start()
        updates.start()
        appUpdater.start()
        // After the current change is done, because the answer changes the model again. Not on the main
        // queue: Bluetooth uses it too, and would wait until the question is answered.
        model.$undecided.receive(on: RunLoop.main).sink { [weak self] _ in self?.askForProfile() }.store(in: &subscriptions)
    }

    /// Asks once per device whether to use the learned or the built-in profile.
    private func askForProfile() {
        guard !isAsking, let conflict = model.undecided.first else { return }
        isAsking = true
        let alert = NSAlert()
        alert.messageText = "Two profiles for “\(conflict.name)”"
        alert.informativeText = "Periphy has an official profile for this device, and there is one of your own. "
            + "Which one should it use? You can change this in the settings."
        alert.addButton(withTitle: "Use Official")
        alert.addButton(withTitle: "Use My Own")
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        isAsking = false
        model.choose(answer == .alertSecondButtonReturn ? .user : .bundled, for: conflict)
    }

    /// macOS 26 adds an icon to items with a standard action, such as `openSettings` or `terminate`.
    /// The other items have none, so these use names of their own.
    private func settingsItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Settings…", action: #selector(showPeriphySettings), keyEquivalent: ",")
        item.target = self
        return item
    }

    private func aboutItem() -> NSMenuItem {
        let item = NSMenuItem(title: "About Periphy", action: #selector(openAbout), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openAbout() {
        about.show()
    }

    @objc private func showPeriphySettings() {
        settings?.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}
