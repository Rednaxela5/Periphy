import Foundation
import IOKit.hid

/// Receives input reports from one interface. It never sends anything.
/// Check `HIDPolicy` before making one: `start` opens the interface.
@MainActor
final class ReportListener {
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
            let listener = Unmanaged<ReportListener>.fromOpaque(context).takeUnretainedValue()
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
