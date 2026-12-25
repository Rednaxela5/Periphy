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

    /// The device sections at the top of the menu, each with a separator below it.
    private var deviceRows: [[InfoRow]] = []
    private var deviceItems: [NSMenuItem] { menu.items.prefix { $0 !== fixedStart }.map { $0 } }

    // Shown only while macOS refuses access.
    private let inputMonitoringRow = NSMenuItem(title: "Allow Input Monitoring…",
                                                action: #selector(openInputMonitoring), keyEquivalent: "")
    private let inputMonitoringNote = InfoRow(.detail)
    private let bluetoothRow = NSMenuItem(title: "Allow Bluetooth…", action: #selector(openBluetooth), keyEquivalent: "")
    private let bluetoothNote = InfoRow(.detail)
    private let accessSeparator = NSMenuItem.separator()
    private let logRow = NSMenuItem(title: "Open Report Log", action: #selector(openReportLog), keyEquivalent: "")

    /// The first row below the devices.
    private var fixedStart: NSMenuItem { inputMonitoringRow }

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
        menu.items = [inputMonitoringRow, inputMonitoringNote, bluetoothRow, bluetoothNote, accessSeparator,
                      logRow, .separator()]
        inputMonitoringNote.show("macOS needs your OK before Periphy can read the dongle.")
        bluetoothNote.show("macOS needs your OK before Periphy can read Bluetooth devices.")
        for row in [inputMonitoringRow, bluetoothRow, logRow] { row.target = self }
        #if DEBUG
        menu.addItem(demo.menuItem)
        menu.addItem(.separator())
        #endif
        menu.addItem(quit)
        statusItem.menu = menu

        // The published values arrive before the properties change, so use the values themselves.
        model.$status.sink { [weak self] status in self?.show(status) }.store(in: &subscriptions)
        model.$inputMonitoringDenied.combineLatest(model.$bluetoothDenied).sink { [weak self] input, bluetooth in
            guard let self else { return }
            for row in [inputMonitoringRow, inputMonitoringNote] { row.isHidden = !input }
            for row in [bluetoothRow, bluetoothNote] { row.isHidden = !bluetooth }
            accessSeparator.isHidden = !input && !bluetooth
        }.store(in: &subscriptions)
    }

    @objc private func openInputMonitoring() { openPrivacyPane("Privacy_ListenEvent") }
    @objc private func openBluetooth() { openPrivacyPane("Privacy_Bluetooth") }

    private func openPrivacyPane(_ name: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(name)") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openReportLog() {
        NSWorkspace.shared.open(model.log.file)
    }

    private func show(_ status: MenuStatus) {
        let primary = status.primary
        if let button = statusItem.button {
            button.image = icon.image(for: primary.icon, type: primary.type)
            button.imagePosition = .imageLeft
            button.title = primary.title.isEmpty ? "" : " \(primary.title)"
            button.setAccessibilityLabel("Periphy, \(primary.name), \(primary.battery)")
        }
        let sections = status.devices.map(Self.rows)
        // Rows are kept while their number stays the same, so an open menu does not flicker.
        if deviceRows.map({ $0.map(\.style) }) != sections.map({ $0.map(\.style) }) {
            rebuild(sections.map { $0.map(\.style) })
        }
        for (rows, section) in zip(deviceRows, sections) {
            for (row, content) in zip(rows, section) { row.show(content.text) }
        }
    }

    private func rebuild(_ sections: [[InfoRow.Style]]) {
        for item in deviceItems { menu.removeItem(item) }
        deviceRows = sections.map { $0.map { InfoRow($0) } }
        var index = 0
        for rows in deviceRows {
            for item in rows as [NSMenuItem] + [.separator()] {
                menu.insertItem(item, at: index)
                index += 1
            }
        }
    }

    private static func rows(for device: StatusText) -> [(style: InfoRow.Style, text: String)] {
        let rows: [(InfoRow.Style, String?)] = [
            (.heading, device.name), (.detail, device.id),
            (.primary, device.battery), (.detail, device.updated), (.detail, device.dpi),
            (.primary, device.connection), (.detail, device.dongle),
        ]
        return rows.compactMap { style, text in text.map { (style, $0) } }
    }
}

extension StatusItemController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // There is no log until the first report arrives.
        item !== logRow || FileManager.default.fileExists(atPath: model.log.file.path)
    }
}
