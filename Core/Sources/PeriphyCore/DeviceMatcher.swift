import Foundation

/// What macOS reports about a connected device.
public struct DeviceDescription: Equatable, Sendable {
    public var connection: ConnectionKind
    public var vendorID: Int?
    public var productID: Int?
    public var usagePage: Int?
    public var usage: Int?
    /// The USB product name or the Bluetooth name.
    public var name: String?
    /// The USB manufacturer name.
    public var manufacturer: String?

    public init(connection: ConnectionKind, vendorID: Int? = nil, productID: Int? = nil,
                usagePage: Int? = nil, usage: Int? = nil, name: String? = nil, manufacturer: String? = nil) {
        self.connection = connection
        self.vendorID = vendorID
        self.productID = productID
        self.usagePage = usagePage
        self.usage = usage
        self.name = name
        self.manufacturer = manufacturer
    }
}

public struct DeviceMatcher: Sendable {
    public let profiles: [Profile]

    public init(profiles: [Profile]) {
        self.profiles = profiles
    }

    /// Every profile that fits. With more than one, the app asks the user.
    ///
    /// USB devices must fit by ID, usage and manufacturer (if the profile names one), then are narrowed by name: profiles naming this
    /// product win over profiles naming none, and profiles naming another product are dropped.
    /// A device without a name keeps every ID match. Bluetooth devices are matched by name only.
    public func matches(for device: DeviceDescription) -> [Profile] {
        let name = Self.clean(device.name)
        if device.connection == .bluetooth {
            guard let name else { return [] }
            return profiles.filter { profile in
                guard let match = profile.connections.bluetooth?.match else { return false }
                return name.contains(match.nameContains.lowercased())
            }
        }
        let candidates = profiles.filter { profile in
            Self.usbMatch(profile, device.connection).map { Self.fits($0, device) } ?? false
        }
        guard let name else { return candidates }
        func product(_ profile: Profile) -> String? {
            Self.clean(Self.usbMatch(profile, device.connection)?.product)
        }
        let named = candidates.filter { product($0) == name }
        return named.isEmpty ? candidates.filter { product($0) == nil } : named
    }

    private static func usbMatch(_ profile: Profile, _ kind: ConnectionKind) -> HIDMatch? {
        switch kind {
        case .receiver: return profile.connections.receiver?.match
        case .usb: return profile.connections.usb?.match
        case .bluetooth: return nil
        }
    }

    private static func fits(_ match: HIDMatch, _ device: DeviceDescription) -> Bool {
        match.vendorID == device.vendorID
            && match.productID == device.productID
            && (match.usagePage == nil || match.usagePage == device.usagePage)
            && (match.usage == nil || match.usage == device.usage)
            && (match.manufacturer == nil || clean(match.manufacturer) == clean(device.manufacturer))
    }

    private static func clean(_ name: String?) -> String? {
        let text = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return text.isEmpty ? nil : text
    }
}
