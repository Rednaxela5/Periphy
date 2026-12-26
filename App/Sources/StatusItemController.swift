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

    /// The device rows at the top of the menu, below the header.
    private var deviceRows: [DeviceRow] = []
    /// Unknown receivers, below the devices.
    private var receiverRows: [NSMenuItem] = []
    private let onLearn: (UnknownReceiver) -> Void

    // Shown only while macOS refuses access.
    private let inputMonitoringRow = NSMenuItem(title: "Allow Input Monitoring…",
                                                action: #selector(openInputMonitoring), keyEquivalent: "")
    private let inputMonitoringNote = InfoRow(.detail)
    private let bluetoothRow = NSMenuItem(title: "Allow Bluetooth…", action: #selector(openBluetooth), keyEquivalent: "")
    private let bluetoothNote = InfoRow(.detail)
    private let accessSeparator = NSMenuItem.separator()
    private let logRow = NSMenuItem(title: "Open Report Log", action: #selector(openReportLog), keyEquivalent: "")

    private let updates: UpdateService
    private let updateRow = NSMenuItem(title: "", action: #selector(checkForDevices), keyEquivalent: "")
    private let appUpdater: AppUpdater
    private let appUpdateRow = NSMenuItem(title: "", action: #selector(checkForAppUpdate), keyEquivalent: "")

    #if DEBUG
    private let demo: DemoMode
    #endif

    init(model: AppModel, updates: UpdateService, appUpdater: AppUpdater, aboutItem: NSMenuItem,
         settingsItem: NSMenuItem, onLearn: @escaping (UnknownReceiver) -> Void) {
        self.model = model
        self.updates = updates
        self.appUpdater = appUpdater
        self.onLearn = onLearn
        #if DEBUG
        demo = DemoMode(model: model)
        #endif
        super.init()

        let quit = NSMenuItem(title: "Quit Periphy", action: #selector(quitPeriphy), keyEquivalent: "q")
        let header = InfoRow(.heading)
        header.show("Devices")
        menu.items = [header, .separator(), inputMonitoringRow, inputMonitoringNote, bluetoothRow, bluetoothNote, accessSeparator,
                      updateRow, logRow, .separator()]
        inputMonitoringNote.show("macOS needs your OK before Periphy can read the dongle.")
        bluetoothNote.show("macOS needs your OK before Periphy can read Bluetooth devices.")
        for row in [inputMonitoringRow, bluetoothRow, logRow, updateRow, appUpdateRow, quit] { row.target = self }
        #if DEBUG
        menu.addItem(demo.menuItem)
        menu.addItem(.separator())
        #endif
        menu.addItem(aboutItem)
        menu.addItem(appUpdateRow)
        menu.addItem(settingsItem)
        menu.addItem(quit)
        statusItem.menu = menu

        // The published values arrive before the properties change, so use the values themselves.
        model.$status.sink { [weak self] status in self?.show(status) }.store(in: &subscriptions)
        updates.$isChecking.sink { [weak self] isChecking in
            self?.updateRow.title = isChecking ? "Checking for New Devices…" : "Check for New Devices"
        }.store(in: &subscriptions)
        appUpdater.$foundVersion.sink { [weak self] version in
            self?.appUpdateRow.title = version.map { "Update to Periphy \($0)…" } ?? "Check for Updates…"
        }.store(in: &subscriptions)
        model.$unknownReceivers.sink { [weak self] in self?.show($0) }.store(in: &subscriptions)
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

    @objc private func checkForDevices() {
        updates.checkAndTell()
    }

    @objc private func checkForAppUpdate() {
        appUpdater.check()
    }

    /// Not `terminate` itself, or macOS 26 gives the item an icon that the others do not have.
    @objc private func quitPeriphy() {
        NSApp.terminate(nil)
    }

    @objc private func openReportLog() {
        model.openReportLog()
    }

    private func show(_ status: MenuStatus) {
        let primary = status.primary
        if let button = statusItem.button {
            button.image = icon.image(for: primary.icon, type: primary.type)
            button.imagePosition = .imageLeft
            button.title = primary.title.isEmpty || !status.showsText ? "" : " \(primary.title)"
            button.setAccessibilityLabel("Periphy, \(primary.name), \(primary.battery)")
        }
        // Rows are kept while the devices stay the same, so an open menu does not flicker.
        if deviceRows.map(\.id) != status.devices.map(\.id) { rebuild(status.devices.map(\.id)) }
        for (row, device) in zip(deviceRows, status.devices) {
            row.show(device.status, image: icon.image(for: device.status.icon, type: device.status.type))
        }
    }

    private func show(_ receivers: [UnknownReceiver]) {
        for row in receiverRows { menu.removeItem(row) }
        receiverRows = receivers.map { receiver in
            let row = NSMenuItem(title: "", action: #selector(learn(_:)), keyEquivalent: "")
            let size = NSFont.menuFont(ofSize: 0).pointSize
            let text = NSMutableAttributedString(string: receiver.name + "\n", attributes: [.font: NSFont.menuFont(ofSize: 0)])
            text.append(NSAttributedString(string: "Battery not supported yet — Learn this device…",
                                           attributes: [.font: NSFont.menuFont(ofSize: size - 1)]))
            row.attributedTitle = text
            row.image = icon.image(for: .waiting, type: receiver.suggestedType)
            row.representedObject = receiver
            row.target = self
            return row
        }
        for (index, row) in receiverRows.enumerated() { menu.insertItem(row, at: 1 + deviceRows.count + index) }
    }

    @objc private func learn(_ sender: NSMenuItem) {
        if let receiver = sender.representedObject as? UnknownReceiver { onLearn(receiver) }
    }

    /// Reuses the rows of devices that are still there.
    private func rebuild(_ ids: [String]) {
        let old = Dictionary(uniqueKeysWithValues: deviceRows.map { ($0.id, $0) })
        for row in deviceRows { menu.removeItem(row) }
        deviceRows = ids.map { old[$0] ?? DeviceRow(id: $0) }
        for (index, row) in deviceRows.enumerated() { menu.insertItem(row, at: index + 1) }
    }
}

/// One device in the menu, with its details in a submenu.
@MainActor
private final class DeviceRow: NSMenuItem {
    let id: String

    private var lines: [InfoRow] = []

    init(id: String) {
        self.id = id
        super.init(title: "", action: nil, keyEquivalent: "")
        submenu = NSMenu()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("not used")
    }

    func show(_ status: StatusText, image new: NSImage) {
        if title != status.row { title = status.row }
        if image !== new { image = new }
        let styles = status.details.map { $0.isPrimary ? InfoRow.Style.primary : .detail }
        if lines.map(\.style) != styles {
            lines = styles.map { InfoRow($0) }
            submenu?.items = lines
        }
        for (line, detail) in zip(lines, status.details) { line.show(detail.text) }
    }
}

extension StatusItemController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // There is no log until the first report arrives.
        if item === logRow { return model.hasReportLog }
        if item === appUpdateRow { return appUpdater.canCheck }
        return item !== updateRow || !updates.isChecking
    }
}
