import Foundation
import IOKit.hid

/// Receives input reports from one interface. It never sends anything.
/// Check `HIDPolicy` before making one: `start` opens the interface.
@MainActor
final class ReportListener {
    private let device: IOHIDDevice
    private let onReport: ([UInt8]) -> Void

    init(device: IOHIDDevice, onReport: @escaping ([UInt8]) -> Void) {
        self.device = device
        self.onReport = onReport
    }

    /// Not exclusive, so other apps can still use the device.
    func start() -> IOReturn {
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { return result }
        let inbox = ReportInbox.of(device)
        inbox.onReport = onReport
        IOHIDDeviceRegisterInputReportCallback(device, inbox.buffer.baseAddress!, inbox.buffer.count, { context, result, _, _, _, report, length in
            guard result == kIOReturnSuccess, let context, length > 0 else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            let inbox = Unmanaged<ReportInbox>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { inbox.onReport?(bytes) }
        }, Unmanaged.passUnretained(inbox).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        return result
    }

    /// Must be called before the listener is released.
    func stop() {
        ReportInbox.of(device).onReport = nil
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }
}

/// Where macOS delivers the reports of one device. macOS never forgets a report callback, even
/// after registering nil, and calls it again when the device is opened a second time. So the
/// callback points to this object, which lives as long as the device, and not to a listener.
@MainActor
private final class ReportInbox {
    private static var key: UInt8 = 0

    let buffer: UnsafeMutableBufferPointer<UInt8>
    var onReport: (([UInt8]) -> Void)?

    static func of(_ device: IOHIDDevice) -> ReportInbox {
        if let inbox = objc_getAssociatedObject(device, &key) as? ReportInbox { return inbox }
        let inbox = ReportInbox(size: IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0)
        objc_setAssociatedObject(device, &key, inbox, .OBJC_ASSOCIATION_RETAIN)
        return inbox
    }

    private init(size: Int) {
        buffer = .allocate(capacity: max(size, 64))
        buffer.initialize(repeating: 0)
    }

    deinit {
        buffer.deallocate()
    }
}
