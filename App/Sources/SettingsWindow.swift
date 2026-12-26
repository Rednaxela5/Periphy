import AppKit
import PeriphyCore
import SwiftUI

/// Opens the settings window. The app has no Dock icon, so it must bring itself to the front.
@MainActor
final class SettingsWindow {
    static let width: CGFloat = 480

    private let model: AppModel
    private let notifications: NotificationService
    private let updater: AppUpdater
    private let share: (Profile) -> Void
    private var window: NSWindow?

    init(model: AppModel, notifications: NotificationService, updater: AppUpdater,
         share: @escaping (Profile) -> Void) {
        self.model = model
        self.notifications = notifications
        self.updater = updater
        self.share = share
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(tab("General", "gearshape", GeneralSettings(model: model, notifications: notifications, updater: updater)))
        tabs.addTabViewItem(tab("Devices", "computermouse", DeviceSettings(model: model, share: share)))
        // The title follows the tab, as in other Mac apps.
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func tab(_ title: String, _ symbol: String, _ view: some View) -> NSTabViewItem {
        let controller = NSHostingController(rootView: view)
        // The window takes the size of the tab.
        controller.sizingOptions = .preferredContentSize
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    /// Never visible without a Dock icon, but its shortcuts work in the settings window.
    static func mainMenu(settings: NSMenuItem) -> NSMenu {
        func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
            NSMenuItem(title: title, action: action, keyEquivalent: key)
        }
        let menus: [(String, [NSMenuItem])] = [
            ("Periphy", [settings, item("Quit Periphy", #selector(NSApplication.terminate(_:)), "q")]),
            ("Edit", [
                item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "Z"),
                item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
                item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
            ]),
            ("Window", [item("Close", #selector(NSWindow.performClose(_:)), "w")]),
        ]
        let main = NSMenu()
        for (title, items) in menus {
            let row = NSMenuItem()
            row.submenu = NSMenu(title: title)
            row.submenu?.items = items
            main.addItem(row)
        }
        return main
    }
}
