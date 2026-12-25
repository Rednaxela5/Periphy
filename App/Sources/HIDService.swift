import AppKit
import IOKit.hid
import os
import PeriphyCore

/// Watches USB for the devices in the profiles and listens to their dongles.
///
/// It only listens: nothing is ever sent to a device. The HID manager is used to find devices and
/// is never opened, because that would open everything it finds. Each interface is opened on its
/// own, only after `HIDPolicy.mayOpen` allows it. Wired devices are never opened, only noticed.
@MainActor
final class HIDService {
    enum Event {
        /// Sent once for every connection at start, then on every change.
        /// The device is nil when it is not there.
        case presence(profileID: String, connection: ConnectionKind, device: USBDevice?)
        case report(profileID: String, bytes: [UInt8])
        /// macOS refuses, or no longer refuses, to let the app read a dongle.
        case accessDenied(Bool)
    }

    private struct Link: Hashable {
        let profileID: String
        let connection: ConnectionKind
    }

    private struct Device {
        let link: Link
        let usb: USBDevice
        /// The interface to listen to. Nil for wired devices and dongles that report nothing.
        let match: HIDMatch?
        var listener: Listener?
        var lastError: IOReturn = kIOReturnSuccess
    }

    private static let retrySeconds: TimeInterval = 3
    /// USB devices can drop out for a moment around sleep.
    private static let settleSeconds: TimeInterval = 5
    private static let longestPauseSeconds: TimeInterval = 30

    private let matcher: DeviceMatcher
    private let onEvent: (Event) -> Void
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "hid")

    private var devices: [IOHIDDevice: Device] = [:]
    private var published: [Link: USBDevice?] = [:]
    private var accessDenied = false
    private var retryTimer: Timer?
    private var pauseCount = 0
    private var paused = false

    init(profiles: [Profile], onEvent: @escaping (Event) -> Void) {
        // Game controllers are left to `ControllerService`. Their interfaces must never be opened.
        matcher = DeviceMatcher(profiles: profiles.filter { $0.type != .controller })
        self.onEvent = onEvent
    }

    /// Call once. The service must live as long as the app, because the callbacks point to it.
    func start() {
        IOHIDManagerSetDeviceMatchingMultiple(manager, matchingDictionaries() as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let service = Unmanaged<HIDService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                service.add(device)
                service.publish()
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            let service = Unmanaged<HIDService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                service.remove(device)
                service.publish()
            }
        }, context)
        // Common modes keep the callbacks coming while the menu is open.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        reconcile()
        publish()

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause(for: Self.longestPauseSeconds) }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pause(for: Self.settleSeconds) }
        }
    }

    // MARK: Finding devices

    private func matchingDictionaries() -> [[String: Int]] {
        matcher.profiles.flatMap { [$0.connections.receiver?.match, $0.connections.usb?.match] }
            .compactMap { $0 }
            .map { match in
                var dictionary = [kIOHIDVendorIDKey: match.vendorID, kIOHIDProductIDKey: match.productID]
                dictionary[kIOHIDPrimaryUsagePageKey] = match.usagePage
                dictionary[kIOHIDPrimaryUsageKey] = match.usage
                return dictionary
            }
    }

    private func add(_ device: IOHIDDevice) {
        guard devices[device] == nil, let interface = Self.interface(of: device) else { return }
        let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
        for connection in [ConnectionKind.receiver, .usb] {
            let manufacturer = IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String
            let found = matcher.matches(for: DeviceDescription(
                connection: connection, vendorID: interface.vendorID, productID: interface.productID,
                usagePage: interface.primary.page, usage: interface.primary.usage, name: name,
                manufacturer: manufacturer))
            guard let profile = found.first else { continue }
            guard found.count == 1 else {
                logger.error("Ignored a device that fits \(found.count) profiles")
                continue
            }
            let receiver = connection == .receiver ? profile.connections.receiver : nil
            devices[device] = Device(link: Link(profileID: profile.id, connection: connection),
                                     usb: USBDevice(key: Self.key(of: device, interface, connection), name: name),
                                     match: receiver?.battery == nil ? receiver?.match : nil)
            open(device)
            return
        }
    }

    private static func key(of device: IOHIDDevice, _ interface: HIDInterface, _ connection: ConnectionKind) -> String {
        let location = IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? Int
        if connection == .receiver {
            return DeviceKey.receiver(vendorID: interface.vendorID, productID: interface.productID, locationID: location)
        }
        return DeviceKey.usb(vendorID: interface.vendorID, productID: interface.productID,
                             serial: IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String,
                             locationID: location)
    }

    private func remove(_ device: IOHIDDevice) {
        devices.removeValue(forKey: device)?.listener?.stop()
        updateRetry()
    }

    /// Compares the known devices with what macOS lists now, in case a change was missed.
    private func reconcile() {
        let listed = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        for device in devices.keys where !listed.contains(device) { remove(device) }
        for device in listed { add(device) }
    }

    private static func interface(of device: IOHIDDevice) -> HIDInterface? {
        func number(_ key: String) -> Int? { IOHIDDeviceGetProperty(device, key as CFString) as? Int }
        guard let vendorID = number(kIOHIDVendorIDKey), let productID = number(kIOHIDProductIDKey),
              let page = number(kIOHIDPrimaryUsagePageKey), let usage = number(kIOHIDPrimaryUsageKey)
        else { return nil }
        let pairs = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Int]] ?? []
        return HIDInterface(vendorID: vendorID, productID: productID, primary: HIDUsage(page: page, usage: usage),
                            all: pairs.map { HIDUsage(page: $0[kIOHIDDeviceUsagePageKey] ?? 0,
                                                      usage: $0[kIOHIDDeviceUsageKey] ?? 0) })
    }

    // MARK: Listening

    /// Opens the interface the profile names. Does nothing for wired devices.
    private func open(_ device: IOHIDDevice) {
        guard var entry = devices[device], entry.listener == nil, let match = entry.match,
              let interface = Self.interface(of: device) else { return }
        guard HIDPolicy.mayOpen(interface, for: match) else {
            logger.error("Refused to open an interface that may carry input")
            return
        }
        let profileID = entry.link.profileID
        let listener = Listener(device: device) { [weak self] bytes in
            self?.onEvent(.report(profileID: profileID, bytes: bytes))
        }
        let result = listener.start()
        if result == kIOReturnSuccess {
            entry.listener = listener
            logger.info("Listening to \(profileID, privacy: .public)")
        } else if result != entry.lastError {
            logger.error("Could not open \(profileID, privacy: .public): 0x\(String(UInt32(bitPattern: result), radix: 16), privacy: .public)")
        }
        entry.lastError = result
        devices[device] = entry
        updateRetry()
    }

    /// Keeps trying while an interface could not be opened, for example because another app holds it.
    private func updateRetry() {
        let failed = devices.values.filter { $0.lastError != kIOReturnSuccess }
        let denied = failed.contains { $0.lastError == kIOReturnNotPermitted || $0.lastError == kIOReturnNotPrivileged }
        if denied != accessDenied {
            accessDenied = denied
            onEvent(.accessDenied(denied))
        }
        if failed.isEmpty {
            retryTimer?.invalidate()
            retryTimer = nil
        } else if retryTimer == nil {
            let timer = Timer(timeInterval: Self.retrySeconds, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.retry() }
            }
            RunLoop.main.add(timer, forMode: .common)
            retryTimer = timer
        }
    }

    private func retry() {
        for (device, entry) in devices where entry.lastError != kIOReturnSuccess { open(device) }
    }

    // MARK: Presence

    private func publish() {
        guard !paused else { return }
        // A wired device can have several interfaces, all with the same key.
        let present = Dictionary(devices.values.map { ($0.link, $0.usb) }) { $0.key <= $1.key ? $0 : $1 }
        for profile in matcher.profiles {
            for connection in [ConnectionKind.receiver, .usb] {
                let link = Link(profileID: profile.id, connection: connection)
                let device = present[link]
                guard published[link] != .some(device) else { continue }
                published[link] = .some(device)
                onEvent(.presence(profileID: profile.id, connection: connection, device: device))
            }
        }
    }

    /// Holds back presence changes around sleep, so a short dropout does not look like unplugging.
    /// The dispatch clock stops while the Mac sleeps, so the time counts from waking up.
    private func pause(for seconds: TimeInterval) {
        paused = true
        pauseCount += 1
        let count = pauseCount
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pauseCount == count else { return }
                self.paused = false
                self.reconcile()
                self.publish()
            }
        }
    }
}

/// Receives input reports from one opened interface.
@MainActor
private final class Listener {
    private let device: IOHIDDevice
    private let onReport: ([UInt8]) -> Void
    private let buffer: UnsafeMutableBufferPointer<UInt8>

    init(device: IOHIDDevice, onReport: @escaping ([UInt8]) -> Void) {
        self.device = device
        self.onReport = onReport
        let size = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0
        buffer = .allocate(capacity: max(size, 64))
        buffer.initialize(repeating: 0)
    }

    deinit {
        buffer.deallocate()
    }

    /// Not exclusive, so other apps can still use the device.
    func start() -> IOReturn {
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess, let base = buffer.baseAddress else { return result }
        IOHIDDeviceRegisterInputReportCallback(device, base, buffer.count, { context, result, _, _, _, report, length in
            guard result == kIOReturnSuccess, let context, length > 0 else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            let listener = Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { listener.onReport(bytes) }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        return result
    }

    /// Must be called before the listener is released.
    func stop() {
        guard let base = buffer.baseAddress else { return }
        IOHIDDeviceRegisterInputReportCallback(device, base, buffer.count, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }
}
