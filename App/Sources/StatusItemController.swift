import AppKit
import Combine
import PeriphyCore

/// The menu bar item and its menu.
@MainActor
final class StatusItemController: NSObject {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()

    private let icon = RingIcon()
    private var subscription: AnyCancellable?

    private let nameRow = InfoRow(.heading)
    private let idRow = InfoRow(.detail)
    private let batteryRow = InfoRow(.primary)
    private let updatedRow = InfoRow(.detail)
    private let dpiRow = InfoRow(.detail)
    private let connectionRow = InfoRow(.primary)
    private let dongleRow = InfoRow(.detail)

    #if DEBUG
    private let demo: DemoMode
    #endif

    init(model: AppModel) {
        #if DEBUG
        demo = DemoMode(model: model)
        #endif
        super.init()

        let quit = NSMenuItem(title: "Quit Periphy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.items = [nameRow, idRow, .separator(),
                      batteryRow, updatedRow, dpiRow, .separator(),
                      connectionRow, dongleRow, .separator()]
        #if DEBUG
        menu.addItem(demo.menuItem)
        menu.addItem(.separator())
        #endif
        menu.addItem(quit)
        statusItem.menu = menu

        // The published value arrives before the property changes, so use the value itself.
        subscription = model.$status.sink { [weak self] status in self?.show(status) }
    }

    private func show(_ status: StatusText) {
        if let button = statusItem.button {
            button.image = icon.image(for: status.icon)
            button.imagePosition = .imageLeft
            button.title = status.title.isEmpty ? "" : " \(status.title)"
            button.setAccessibilityLabel("Periphy, \(status.battery)")
        }
        nameRow.show(status.name)
        idRow.show(status.id)
        batteryRow.show(status.battery)
        updatedRow.show(status.updated)
        dpiRow.show(status.dpi)
        connectionRow.show(status.connection)
        dongleRow.show(status.dongle)
    }
}
