import AppKit
import Combine
import PeriphyCore

/// The menu bar item and its menu.
@MainActor
final class StatusItemController: NSObject {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()

    private let icon = RingIcon()
    private let model: AppModel
    private var subscriptions: Set<AnyCancellable> = []

    private let nameRow = InfoRow(.heading)
    private let idRow = InfoRow(.detail)
    private let batteryRow = InfoRow(.primary)
    private let updatedRow = InfoRow(.detail)
    private let dpiRow = InfoRow(.detail)
    private let connectionRow = InfoRow(.primary)
    private let dongleRow = InfoRow(.detail)

    // Shown only while macOS refuses access to the dongle.
    private let accessRow = NSMenuItem(title: "Allow Input Monitoring…", action: #selector(openInputMonitoring),
                                       keyEquivalent: "")
    private let accessNote = InfoRow(.detail)
    private let accessSeparator = NSMenuItem.separator()
    private let logRow = NSMenuItem(title: "Open Report Log", action: #selector(openReportLog), keyEquivalent: "")

    #if DEBUG
    private let demo: DemoMode
    #endif

    init(model: AppModel) {
        self.model = model
        #if DEBUG
        demo = DemoMode(model: model)
        #endif
        super.init()

        let quit = NSMenuItem(title: "Quit Periphy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.items = [nameRow, idRow, .separator(),
                      batteryRow, updatedRow, dpiRow, .separator(),
                      connectionRow, dongleRow, .separator(),
                      accessRow, accessNote, accessSeparator,
                      logRow, .separator()]
        accessRow.target = self
        accessNote.show("macOS needs your OK before Periphy can read the dongle.")
        logRow.target = self
        #if DEBUG
        menu.addItem(demo.menuItem)
        menu.addItem(.separator())
        #endif
        menu.addItem(quit)
        statusItem.menu = menu

        // The published value arrives before the property changes, so use the value itself.
        model.$status.sink { [weak self] status in self?.show(status) }.store(in: &subscriptions)
        model.$accessDenied.sink { [weak self] denied in
            guard let self else { return }
            for row in [accessRow, accessNote, accessSeparator] { row.isHidden = !denied }
        }.store(in: &subscriptions)
    }

    @objc private func openInputMonitoring() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }

    @objc private func openReportLog() {
        NSWorkspace.shared.open(model.log.file)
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

extension StatusItemController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // There is no log until the first report arrives.
        item !== logRow || FileManager.default.fileExists(atPath: model.log.file.path)
    }
}
