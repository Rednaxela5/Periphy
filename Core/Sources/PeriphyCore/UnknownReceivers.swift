/// One HID interface of a USB device, as macOS lists it. Nothing is opened to learn this.
public struct USBInterface: Equatable, Sendable {
    public var interface: HIDInterface
    public var product: String?
    public var manufacturer: String?
    public var locationID: Int?
    /// Whether every message starts with a report number.
    public var usesReportIDs: Bool

    public init(interface: HIDInterface, product: String?, manufacturer: String? = nil, locationID: Int? = nil,
                usesReportIDs: Bool = false) {
        self.interface = interface
        self.product = product
        self.manufacturer = manufacturer
        self.locationID = locationID
        self.usesReportIDs = usesReportIDs
    }

    /// The same for every interface of one device.
    public var deviceKey: String {
        DeviceKey.receiver(vendorID: interface.vendorID, productID: interface.productID, locationID: locationID)
    }
}

/// A USB receiver without a profile that the tutorial can listen to.
public struct UnknownReceiver: Equatable, Sendable, Identifiable {
    /// A `DeviceKey`.
    public let id: String
    public let vendorID: Int
    public let productID: Int
    public let product: String?
    /// A first guess for the tutorial.
    public let suggestedType: DeviceType

    public var name: String { product ?? "Unknown receiver" }

    /// Whether an interface belongs to this receiver, in whatever port it is now.
    public func owns(_ other: USBInterface) -> Bool {
        other.interface.vendorID == vendorID && other.interface.productID == productID && other.product == product
    }

    /// Receivers no profile fits, with at least one interface that carries only vendor data.
    ///
    /// macOS does not say what a receiver is, so a device on a cable can be in here too.
    /// Apple's own devices and everything that looks like a game controller are left out.
    public static func find(in interfaces: [USBInterface], profiles: [Profile]) -> [UnknownReceiver] {
        let matcher = DeviceMatcher(profiles: profiles)
        let controllerMakers = Set(profiles.filter { $0.type == .controller }
            .flatMap { [$0.connections.receiver?.match.manufacturer, $0.connections.usb?.match.manufacturer] }
            .compactMap { $0?.lowercased() })

        func isKnown(_ item: USBInterface) -> Bool {
            [ConnectionKind.receiver, .usb].contains { connection in
                !matcher.matches(for: DeviceDescription(
                    connection: connection, vendorID: item.interface.vendorID, productID: item.interface.productID,
                    usagePage: item.interface.primary.page, usage: item.interface.primary.usage,
                    name: item.product, manufacturer: item.manufacturer)).isEmpty
            }
        }

        return Dictionary(grouping: interfaces, by: \.deviceKey).compactMap { key, items in
            let first = items[0]
            let usages = items.flatMap { [$0.interface.primary] + $0.interface.all }
            let isController = usages.contains { $0.page == 1 && [4, 5].contains($0.usage) }
                || items.contains { controllerMakers.contains($0.manufacturer?.lowercased() ?? "") }
            guard first.interface.vendorID != 0x05AC, !isController, !items.contains(where: isKnown),
                  items.contains(where: { HIDPolicy.mayLearn($0.interface) }) else { return nil }
            let type: DeviceType
            if usages.contains(HIDUsage(page: 1, usage: 2)) {
                type = .mouse
            } else if usages.contains(HIDUsage(page: 1, usage: 6)) {
                type = .keyboard
            } else {
                type = usages.contains(HIDUsage(page: 12, usage: 1)) ? .headset : .other
            }
            return UnknownReceiver(id: key, vendorID: first.interface.vendorID, productID: first.interface.productID,
                                   product: first.product, suggestedType: type)
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
}

/// Reads the one thing needed from a HID report descriptor.
public enum ReportDescriptor {
    /// Whether it numbers its reports. Every item starts with a byte holding its size and kind.
    public static func usesReportIDs(_ bytes: [UInt8]) -> Bool {
        var index = 0
        while index < bytes.count {
            let prefix = bytes[index]
            if prefix == 0xFE {  // a long item: its size is in the next byte
                guard index + 1 < bytes.count else { return false }
                index += 3 + Int(bytes[index + 1])
                continue
            }
            if prefix & 0xFC == 0x84 { return true }
            let size = Int(prefix & 0x03)
            index += 1 + (size == 3 ? 4 : size)
        }
        return false
    }
}
