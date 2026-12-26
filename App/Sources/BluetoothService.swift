import CoreBluetooth
import IOKit.hid
import os
import PeriphyCore

/// Reads the standard battery service of Bluetooth devices that are already connected to the Mac.
/// It never scans, pairs or writes to a device, apart from subscribing to battery changes.
@MainActor
final class BluetoothService: NSObject {
    enum Event {
        case reading(BluetoothReading)
        /// The device left, or Bluetooth was turned off.
        case gone(peripheralID: String)
        /// macOS does not, or does again, let the app use Bluetooth.
        case accessDenied(Bool)
    }

    private struct Device {
        /// Must be retained, or CoreBluetooth forgets the connection.
        let peripheral: CBPeripheral
        let since: ContinuousClock.Instant
        var pnpID: PnPID?
        var level: Int?
        var type: DeviceType?
    }

    /// macOS does not announce devices that other apps or the system connected, so ask regularly.
    private static let pollSeconds: TimeInterval = 10
    /// How long a device may take until its first level.
    private static let answerTime = Duration.seconds(20)
    /// How long to leave a device alone that did not answer.
    private static let restTime = Duration.seconds(60)

    private static let batteryService = CBUUID(string: "180F")
    private static let batteryLevel = CBUUID(string: "2A19")
    private static let deviceInformation = CBUUID(string: "180A")
    private static let pnpID = CBUUID(string: "2A50")

    private let onEvent: (Event) -> Void
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "bluetooth")
    private let clock = ContinuousClock()
    private var central: CBCentralManager?
    private var devices: [UUID: Device] = [:]
    private var resting: [UUID: ContinuousClock.Instant] = [:]
    private var timer: Timer?

    init(onEvent: @escaping (Event) -> Void) {
        self.onEvent = onEvent
    }

    /// Call once. macOS asks the user for permission here the first time.
    func start() {
        central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        let timer = Timer(timeInterval: Self.pollSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Reports every level again, for a receiver that has forgotten them.
    func republish() {
        for (id, device) in devices where device.level != nil { report(id) }
    }

    private func poll() {
        guard let central, central.state == .poweredOn else { return }
        dropSilentDevices(central)
        let now = clock.now
        resting = resting.filter { $0.value > now }
        for peripheral in central.retrieveConnectedPeripherals(withServices: [Self.batteryService])
        where devices[peripheral.identifier] == nil && resting[peripheral.identifier] == nil {
            devices[peripheral.identifier] = Device(peripheral: peripheral, since: now)
            peripheral.delegate = self
            central.connect(peripheral)
        }
        // macOS may list the HID side of a device later than its battery.
        for (id, device) in devices where device.level != nil && device.type == nil { report(id) }
    }

    private func dropSilentDevices(_ central: CBCentralManager) {
        let now = clock.now
        for (id, device) in devices where device.level == nil && now - device.since > Self.answerTime {
            logger.info("A device gave no battery level in time")
            central.cancelPeripheralConnection(device.peripheral)
            devices[id] = nil
            resting[id] = now + Self.restTime
        }
    }

    private func drop(_ id: UUID) {
        guard let device = devices.removeValue(forKey: id), device.level != nil else { return }
        onEvent(.gone(peripheralID: id.uuidString))
    }

    /// Passes on the last level with everything known about the device.
    private func report(_ id: UUID) {
        guard var device = devices[id], let level = device.level else { return }
        let name = device.peripheral.name
        if device.type == nil {
            device.type = HIDListing.type(name: name, pnpID: device.pnpID)
            devices[id] = device
        }
        // Controllers are read through the GameController framework only.
        if device.type == .controller {
            onEvent(.gone(peripheralID: id.uuidString))
            return
        }
        onEvent(.reading(BluetoothReading(peripheralID: id.uuidString, name: name, type: device.type,
                                          vendorID: device.pnpID?.vendorID, productID: device.pnpID?.productID,
                                          level: level)))
    }
}

// The manager uses the main queue, so every callback arrives on the main actor.

extension BluetoothService: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        logger.info("Bluetooth state \(central.state.rawValue)")
        onEvent(.accessDenied(central.state == .unauthorized))
        if central.state == .poweredOn {
            poll()
        } else {
            for id in Array(devices.keys) { drop(id) }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.batteryService, Self.deviceInformation])
    }

    // After a failure or disconnect, the next poll finds the device again if it is back.

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        drop(peripheral.identifier)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        drop(peripheral.identifier)
    }
}

extension BluetoothService: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] {
            switch service.uuid {
            case Self.batteryService: peripheral.discoverCharacteristics([Self.batteryLevel], for: service)
            case Self.deviceInformation: peripheral.discoverCharacteristics([Self.pnpID], for: service)
            default: break
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        peripheral.discoverServices([Self.batteryService, Self.deviceInformation])
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case Self.batteryLevel:
                peripheral.readValue(for: characteristic)
                peripheral.setNotifyValue(true, for: characteristic)
            case Self.pnpID:
                peripheral.readValue(for: characteristic)
            default: break
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error {
            logger.error("Could not subscribe to battery changes: \(error.localizedDescription, privacy: .public)")
        } else {
            logger.info("Subscribed to battery changes: \(characteristic.isNotifying)")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier
        // Without the ID everything still works, so an error there needs no handling.
        guard error == nil, let value = characteristic.value, devices[id] != nil else { return }
        switch characteristic.uuid {
        case Self.batteryLevel:
            guard let level = value.first, level <= 100 else { return }
            let isFirst = devices[id]?.level == nil
            devices[id]?.level = Int(level)
            if isFirst { logger.info("Reading a Bluetooth device") }
            logger.debug("Bluetooth level \(level)")
            report(id)
        case Self.pnpID:
            devices[id]?.pnpID = PnPID([UInt8](value))
            report(id)
        default: break
        }
    }
}

/// Looks up what macOS already lists about Bluetooth HID devices. It opens no device.
private enum HIDListing {
    static func type(name: String?, pnpID: PnPID?) -> DeviceType? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOHIDDeviceKey), &iterator)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var usages: [HIDUsage] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard (property(kIOHIDTransportKey) as? String)?.hasPrefix("Bluetooth") == true,
                  let page = property(kIOHIDPrimaryUsagePageKey) as? Int,
                  let usage = property(kIOHIDPrimaryUsageKey) as? Int else { continue }
            let sameName = name != nil && property(kIOHIDProductKey) as? String == name
            let sameID = pnpID != nil && property(kIOHIDVendorIDKey) as? Int == pnpID?.vendorID
                && property(kIOHIDProductIDKey) as? Int == pnpID?.productID
            if sameName || sameID { usages.append(HIDUsage(page: page, usage: usage)) }
        }
        return DeviceType(primaryUsages: usages)
    }
}
