#if DEBUG
import AppKit
import PeriphyCore

/// Fake states for checking the icon and menu without hardware.
/// They go through the real `BatteryState`, so its rules apply.
enum DemoState: CaseIterable {
    case wireless, low, wired, asleep, waiting, bluetooth, twoDevices

    var title: String {
        switch self {
        case .wireless: return "Wireless, 79%"
        case .low: return "Low, 15%"
        case .wired: return "Charging, Wired"
        case .asleep: return "Asleep, 74%"
        case .waiting: return "Waiting for a Reading"
        case .bluetooth: return "Bluetooth, 62%"
        case .twoDevices: return "Mouse and Keyboard"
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
        case .wireless, .twoDevices:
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
        return { now in
            let mouse = StatusText(display: display, device: device, donglePresent: self != .bluetooth, now: now)
            guard self == .twoDevices else { return MenuStatus(primary: mouse, devices: [mouse]) }
            let other = StatusText(display: keyboardDisplay, type: .keyboard,
                                   device: .init(connection: .bluetooth, name: "Demo Keyboard"),
                                   donglePresent: nil, showsDPI: false, now: now)
            return MenuStatus(primary: other, devices: [mouse, other])
        }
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
