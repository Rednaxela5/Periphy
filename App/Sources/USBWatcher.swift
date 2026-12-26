import Combine
import Foundation
import IOKit.hid
import os
import PeriphyCore

/// Lists the HID interfaces of every USB device, to find receivers without a profile and to notice
/// a device on its cable. The HID manager is never opened, and neither is any device.
@MainActor
final class USBWatcher {
    @Published private(set) var interfaces: [USBInterface] = []

    /// macOS adds the interfaces of one device one after the other.
    private static let settleSeconds: TimeInterval = 0.5

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var isUpdating = false

    /// Call once. The watcher must live as long as the app, because the callbacks point to it.
    func start() {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDTransportKey: kIOHIDTransportUSBValue] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let changed: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            let watcher = Unmanaged<USBWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.updateSoon() }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, changed, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, changed, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        updateSoon()
    }

    private func updateSoon() {
        guard !isUpdating else { return }
        isUpdating = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleSeconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isUpdating = false
                // macOS lists devices in no fixed order.
                let new = self.devices.compactMap(Self.usbInterface).sorted { Self.sortKey($0) < Self.sortKey($1) }
                if new != self.interfaces { self.interfaces = new }
            }
        }
    }

    var devices: [IOHIDDevice] { Array(IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []) }

    /// Reads only what macOS lists about a device. This does not open it.
    static func usbInterface(of device: IOHIDDevice) -> USBInterface? {
        guard let interface = HIDService.interface(of: device) else { return nil }
        func property<Value>(_ key: String) -> Value? { IOHIDDeviceGetProperty(device, key as CFString) as? Value }
        let descriptor: Data? = property(kIOHIDReportDescriptorKey)
        let product = (property(kIOHIDProductKey) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return USBInterface(interface: interface, product: product?.isEmpty == true ? nil : product,
                            manufacturer: property(kIOHIDManufacturerKey), locationID: property(kIOHIDLocationIDKey),
                            usesReportIDs: descriptor.map { ReportDescriptor.usesReportIDs([UInt8]($0)) } ?? false)
    }

    private static func sortKey(_ item: USBInterface) -> (String, Int, Int) {
        (item.deviceKey, item.interface.primary.page, item.interface.primary.usage)
    }
}

/// Listens to the vendor interfaces of one unknown receiver, for the tutorial. It only listens.
@MainActor
final class LearnRecorder {
    /// Why macOS would not open an interface. Nil if at least one is open.
    private(set) var error: IOReturn?
    private(set) var isListening = false

    private let receiver: UnknownReceiver
    private let onMessage: (USBInterface, [UInt8]) -> Void
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "learn")
    private var listeners: [IOHIDDevice: ReportListener] = [:]

    init(receiver: UnknownReceiver, onMessage: @escaping (USBInterface, [UInt8]) -> Void) {
        self.receiver = receiver
        self.onMessage = onMessage
    }

    /// Call at the start and whenever the USB devices change. The receiver may move to another port.
    func update(_ devices: [IOHIDDevice]) {
        for (device, listener) in listeners where !devices.contains(device) {
            listener.stop()
            listeners[device] = nil
        }
        error = nil
        for device in devices where listeners[device] == nil {
            // Keyboard, mouse and media key interfaces stop here, before anything is opened.
            guard let item = USBWatcher.usbInterface(of: device), receiver.owns(item),
                  HIDPolicy.mayLearn(item.interface) else { continue }
            let listener = ReportListener(device: device) { [weak self] in self?.onMessage(item, $0) }
            let result = listener.start()
            let usage = item.interface.primary
            if result == kIOReturnSuccess {
                listeners[device] = listener
                logger.info("Listening to usage \(usage.page)/\(usage.usage)")
            } else {
                error = result
                logger.error("Could not open usage \(usage.page)/\(usage.usage): 0x\(String(UInt32(bitPattern: result), radix: 16), privacy: .public)")
            }
        }
        isListening = !listeners.isEmpty
        if isListening { error = nil }
    }

    /// Must be called before the recorder is released.
    func stop() {
        for listener in listeners.values { listener.stop() }
        listeners = [:]
        isListening = false
    }
}
