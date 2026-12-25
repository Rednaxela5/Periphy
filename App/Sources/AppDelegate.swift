import AppKit
import Combine

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Kept here because `NSApplication` does not retain its delegate.
    private static let shared = AppDelegate()

    private let model = AppModel.standard()
    private let notifications = NotificationService()
    private var settings: SettingsWindow?
    private var statusItem: StatusItemController?
    private var notices: AnyCancellable?

    static func main() {
        NSApplication.shared.delegate = shared
        NSApplication.shared.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings = SettingsWindow(model: model, notifications: notifications)
        statusItem = StatusItemController(model: model, settingsItem: settingsItem())
        NSApp.mainMenu = SettingsWindow.mainMenu(settings: settingsItem())
        notices = model.notices.sink { [weak self] in self?.notifications.show($0) }
        model.start()
    }

    private func settingsItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        item.target = self
        return item
    }

    @objc private func openSettings() {
        settings?.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}
