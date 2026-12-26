import GameController
import IOKit.hid
import os
import PeriphyCore

/// Lists game controllers with their battery, read only through Apple's GameController framework.
///
/// USB gamepads are counted to spot 2.4GHz receivers. The HID manager for that is never opened,
/// and neither is any controller, so no input is read.
@MainActor
final class ControllerService {
    private static let pollSeconds: TimeInterval = 5

    private let onChange: ([ControllerReading], [Gamepad]) -> Void
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "controllers")
    private var timer: Timer?
    private var lastCounts = [0, 0]

    init(onChange: @escaping ([ControllerReading], [Gamepad]) -> Void) {
        self.onChange = onChange
    }

    /// Call once. The service must live as long as the app, because the callbacks point to it.
    func start() {
        // Without this, macOS tells only the frontmost app about controllers.
        GCController.shouldMonitorBackgroundEvents = true
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }

        let gamepadUsages = [kHIDUsage_GD_Joystick, kHIDUsage_GD_GamePad].map {
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: $0]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, gamepadUsages as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let changed: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            let service = Unmanaged<ControllerService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.refresh() }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, changed, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, changed, context)
        // Common modes keep the callbacks coming while the menu is open.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        let timer = Timer(timeInterval: Self.pollSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    /// Also call this when the receiver of the changes has forgotten them.
    func refresh() {
        let readings = GCController.controllers().map(Self.reading)
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let gamepads = devices.compactMap(Self.gamepad)
        let counts = [readings.count, gamepads.count]
        if counts != lastCounts {
            lastCounts = counts
            logger.info("GameController lists \(counts[0]), macOS lists \(counts[1]) gamepads")
        }
        onChange(readings, gamepads)
    }

    private static func reading(of controller: GCController) -> ControllerReading {
        let battery = controller.battery
        let state: ControllerReading.State
        switch battery?.batteryState {
        case .discharging?: state = .onBattery
        case .charging?: state = .charging
        case .full?: state = .full
        default: state = .unknown
        }
        return ControllerReading(name: controller.vendorName ?? "Controller", category: controller.productCategory,
                                 level: battery.map { min(max(Int(($0.batteryLevel * 100).rounded()), 0), 100) },
                                 state: state)
    }

    /// Reads only what macOS lists about a device. This does not open it.
    private static func gamepad(of device: IOHIDDevice) -> Gamepad? {
        func property<Value>(_ key: String) -> Value? { IOHIDDeviceGetProperty(device, key as CFString) as? Value }
        guard let vendorID: Int = property(kIOHIDVendorIDKey), vendorID != 0,
              let productID: Int = property(kIOHIDProductIDKey),
              let transport: String = property(kIOHIDTransportKey) else { return nil }
        let isUSB = transport == kIOHIDTransportUSBValue
        guard isUSB || transport.hasPrefix("Bluetooth") else { return nil }
        return Gamepad(vendorID: vendorID, productID: productID, product: property(kIOHIDProductKey),
                       manufacturer: property(kIOHIDManufacturerKey),
                       serial: property(kIOHIDSerialNumberKey), locationID: property(kIOHIDLocationIDKey), isUSB: isUSB)
    }
}
