#if DEBUG
import AppKit
import PeriphyCore

/// Fake states for checking the icon and menu without hardware.
/// They go through the real `BatteryState`, so its rules apply.
enum DemoState: CaseIterable {
    case wireless, low, wired, asleep, waiting, bluetooth, twoDevices, controllers

    var title: String {
        switch self {
        case .wireless: return "Wireless, 79%"
        case .low: return "Low, 15%"
        case .wired: return "Charging, Wired"
        case .asleep: return "Asleep, 74%"
        case .waiting: return "Waiting for a Reading"
        case .bluetooth: return "Bluetooth, 62%"
        case .twoDevices: return "Mouse and Keyboard"
        case .controllers: return "Game Controllers"
        }
    }

    var device: ConnectedDevice {
        switch self {
        case .wired:
            return .init(connection: .usb, name: "AJAZZ AJ179 V2 MAX", vendorID: 0x248A, productID: 0x5D2E)
        case .bluetooth:
            return .init(connection: .bluetooth, name: "AJ179 V2 MAX", vendorID: 0x17EF, productID: 0x61DC)
        default:
            return .init(connection: .receiver, name: "AJAZZ AJ179 V2 MAX", vendorID: 0x249A, productID: 0x5C2F)
        }
    }

    func batteryState(at now: Date) -> BatteryState {
        var state = BatteryState(quirks: [.chargingReportsFull, .ignoreFirstFullAfterUnplug, .offlineRepeatsLastValues])
        func send(_ input: BatteryState.Input, minutesAgo: Double = 0) {
            _ = state.apply(input, at: now.addingTimeInterval(-minutesAgo * 60))
        }
        func reading(_ percent: Int, online: Bool = true) -> BatteryState.Input {
            .message(.battery(percent: percent, charging: false, online: online))
        }
        send(.message(.dpi(dpi: 1200, stage: 3)))
        switch self {
        case .wireless, .twoDevices, .controllers:
            send(reading(79))
        case .low:
            send(reading(15))
        case .wired:
            send(reading(40), minutesAgo: 70)
            send(.wiredPresent(true), minutesAgo: 65)
        case .asleep:
            send(reading(74), minutesAgo: 12)
            send(reading(74, online: false))
        case .waiting:
            send(.wiredPresent(true), minutesAgo: 90)
            send(.wiredPresent(false))
            send(reading(100))  // the leftover 100%, which must be ignored
        case .bluetooth:
            send(.bluetoothLevel(62))
        }
        return state
    }

    /// Made once, so the ages in it grow like real ones.
    func status(from start: Date) -> (Date) -> MenuStatus {
        let display = batteryState(at: start).display
        var keyboard = BatteryState()
        _ = keyboard.apply(.bluetoothLevel(35), at: start)
        let keyboardDisplay = keyboard.display
        let controllers = Self.controllerList(at: start)
        return { now in
            let mouse = DeviceEntry(id: "demo-mouse", status: StatusText(
                display: display, device: device, donglePresent: self != .bluetooth, now: now))
            switch self {
            case .twoDevices:
                let keyboard = DeviceEntry(id: "demo-keyboard", status: StatusText(
                    display: keyboardDisplay, type: .keyboard,
                    device: .init(connection: .bluetooth, name: "Demo Keyboard"),
                    donglePresent: nil, showsDPI: false, now: now))
                return MenuStatus(primary: keyboard.status, devices: [mouse, keyboard])
            case .controllers:
                let controllers = controllers.visible(at: now)
                return MenuStatus(primary: controllers[0].status, devices: [mouse] + controllers)
            default:
                return MenuStatus(primary: mouse.status, devices: [mouse])
            }
        }
    }

    /// One controller on Bluetooth and four receivers. GameController lists only two of those.
    private static func controllerList(at start: Date) -> DeviceList {
        let nova = Gamepad(vendorID: 0x057E, productID: 0x2009, product: "Pro Controller", manufacturer: "Zikway")
        let nova2 = Gamepad(vendorID: 0x054C, productID: 0x09CC, product: "Wireless Controller",
                            manufacturer: "Sony Computer Entertainment")
        var list = DeviceList(profiles: AppModel.bundledProfiles())
        _ = list.setControllers(readings: [
            .init(name: "Gamesir Nova Lite Pink", category: "DualShock 4", level: 75, state: .onBattery),
            .init(name: "Pro Controller", category: "Switch Pro Controller", level: 100, state: .charging),
            .init(name: "Wireless Controller", category: "DualShock 4", level: 100, state: .charging),
        ], gamepads: [nova, nova, nova, nova2], at: start)
        return list
    }
}

/// The Demo submenu.
@MainActor
final class DemoMode: NSObject {
    let menuItem = NSMenuItem(title: "Demo", action: nil, keyEquivalent: "")

    private static let cycleSeconds: TimeInterval = 3

    private let model: AppModel
    private var stateRows: [(state: DemoState, row: NSMenuItem)] = []
    private let cycleRow = NSMenuItem(title: "Cycle All", action: #selector(toggleCycle), keyEquivalent: "")
    private let unknownRow = NSMenuItem(title: "Pretend the AJ179 Is Unknown", action: #selector(toggleUnknown), keyEquivalent: "")
    private var timer: Timer?
    private var current: DemoState?

    init(model: AppModel) {
        self.model = model
        super.init()
        let submenu = NSMenu()
        for state in DemoState.allCases {
            let row = NSMenuItem(title: state.title, action: #selector(pick(_:)), keyEquivalent: "")
            row.target = self
            stateRows.append((state, row))
            submenu.addItem(row)
        }
        submenu.addItem(.separator())
        cycleRow.target = self
        submenu.addItem(cycleRow)
        let stopRow = NSMenuItem(title: "Stop Demo", action: #selector(stop), keyEquivalent: "")
        stopRow.target = self
        submenu.addItem(stopRow)
        submenu.addItem(.separator())
        for (title, action) in [("Low Battery Notification", #selector(notifyLow)),
                                ("Charge Reminder Notification", #selector(notifyCharged)),
                                ("Unknown Flag Notification", #selector(notifyUnknown))] {
            let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
            row.target = self
            submenu.addItem(row)
        }
        submenu.addItem(.separator())
        unknownRow.target = self
        submenu.addItem(unknownRow)
        menuItem.submenu = submenu
    }

    func show(_ state: DemoState?) {
        current = state
        model.demo = state?.status(from: Date())
        for (rowState, row) in stateRows { row.state = rowState == state ? .on : .off }
    }

    @objc private func pick(_ sender: NSMenuItem) {
        endCycle()
        show(stateRows.first { $0.row === sender }?.state)
    }

    @objc private func toggleCycle() {
        if timer != nil {
            endCycle()
            return
        }
        cycleRow.state = .on
        showNext()
        let timer = Timer(timeInterval: Self.cycleSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.showNext() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Until the app quits. For trying the tutorial with a device that has a profile.
    @objc private func toggleUnknown() {
        unknownRow.state = unknownRow.state == .on ? .off : .on
        model.pretendUnknown(unknownRow.state == .on, vendorID: 0x249A, productID: 0x5C2F)
    }

    @objc private func notifyLow() { notify(.lowBattery(percent: 15)) }
    @objc private func notifyCharged() { notify(.chargeReminder(since: Date().addingTimeInterval(-7200))) }
    @objc private func notifyUnknown() { notify(.maybeFull) }

    private func notify(_ notice: BatteryState.Notice) {
        model.notices.send(DeviceNotice(deviceID: "demo", name: "Demo Mouse", notice: notice))
    }

    @objc private func stop() {
        endCycle()
        show(nil)
    }

    private func endCycle() {
        timer?.invalidate()
        timer = nil
        cycleRow.state = .off
    }

    private func showNext() {
        let all = DemoState.allCases
        let index = current.flatMap(all.firstIndex(of:)).map { ($0 + 1) % all.count } ?? 0
        show(all[index])
    }
}
#endif
