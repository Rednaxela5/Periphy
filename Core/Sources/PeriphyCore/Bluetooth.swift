/// The PnP ID characteristic (0x2A50) of the Device Information service.
public struct PnPID: Equatable, Sendable {
    /// Who assigned the vendor ID: 1 = Bluetooth SIG, 2 = USB Implementers Forum.
    public let source: Int
    public let vendorID: Int
    public let productID: Int

    /// Byte 0 is the source, bytes 1-2 the vendor ID and 3-4 the product ID, both little-endian.
    public init?(_ bytes: [UInt8]) {
        guard bytes.count >= 5 else { return nil }
        source = Int(bytes[0])
        vendorID = Int(bytes[1]) | Int(bytes[2]) << 8
        productID = Int(bytes[3]) | Int(bytes[4]) << 8
    }
}

/// A battery level read from a connected Bluetooth device.
public struct BluetoothReading: Equatable, Sendable {
    /// The identifier this Mac gave the device.
    public var peripheralID: String
    public var name: String?
    /// Nil when macOS does not say what kind of device it is.
    public var type: DeviceType?
    public var vendorID: Int?
    public var productID: Int?
    public var level: Int

    public init(peripheralID: String, name: String?, type: DeviceType? = nil,
                vendorID: Int? = nil, productID: Int? = nil, level: Int) {
        self.peripheralID = peripheralID
        self.name = name
        self.type = type
        self.vendorID = vendorID
        self.productID = productID
        self.level = level
    }
}

extension DeviceType {
    /// For sentences such as "Turn the mouse off".
    public var noun: String { self == .other ? "device" : rawValue }

    /// The kind of device, from the main usages of its HID interfaces. Nil if they do not tell.
    public init?(primaryUsages: [HIDUsage]) {
        let usages = primaryUsages.filter { $0.page == 1 }.map(\.usage)
        if usages.contains(where: [4, 5].contains) {
            self = .controller
        } else if usages.contains(where: [6, 7].contains) {
            self = .keyboard
        } else if usages.contains(where: [1, 2].contains) {
            self = .mouse
        } else {
            return nil
        }
    }
}
