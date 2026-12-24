import Foundation
import PeriphyCore

/// Holds the battery state of the device and publishes what the menu bar item shows.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var status: StatusText

    private var state: BatteryState
    private var device: ConnectedDevice?
    private var donglePresent = false
    private var timer: Timer?

    init() {
        state = BatteryState()
        status = StatusText(display: state.display, device: nil, donglePresent: false, now: Date())
    }

    func start() {
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply(.tick) }
        }
        // Common modes keep the timer running while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func apply(_ input: BatteryState.Input) {
        // The returned notices become notifications once real devices are connected.
        _ = state.apply(input, at: Date())
        refresh()
    }

    /// Replaces everything at once, for example when another device is shown.
    func show(_ state: BatteryState, device: ConnectedDevice?, donglePresent: Bool) {
        self.state = state
        self.device = device
        self.donglePresent = donglePresent
        refresh()
    }

    private func refresh() {
        let new = StatusText(display: state.display, device: device, donglePresent: donglePresent, now: Date())
        if new != status { status = new }
    }
}
