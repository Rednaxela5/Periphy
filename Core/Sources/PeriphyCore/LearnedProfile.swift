import Foundation

/// Everything the tutorial found out, ready to become a profile.
public struct LearnedProfile: Sendable {
    /// The device on its cable.
    public struct Cable: Equatable, Sendable {
        public let vendorID: Int
        public let productID: Int
        public let product: String?

        public init(vendorID: Int, productID: Int, product: String?) {
            self.vendorID = vendorID
            self.productID = productID
            self.product = product
        }
    }

    public var name: String
    public var brand: String
    public var type: DeviceType
    public var receiver: UnknownReceiver
    public var cable: Cable?
    public var bluetoothName: String?
    public var analysis: LearnAnalysis

    public init(name: String, brand: String, type: DeviceType, receiver: UnknownReceiver, cable: Cable?,
                bluetoothName: String?, analysis: LearnAnalysis) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.brand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        self.type = type
        self.receiver = receiver
        self.cable = cable
        self.bluetoothName = bluetoothName
        self.analysis = analysis
    }

    /// The name as lowercase words. The receiver's IDs if the name has no such letters.
    public var id: String {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        // "Sam's Mouse" becomes sams-mouse.
        let words = plain.lowercased().filter { !"'’".contains($0) }.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        if !words.isEmpty { return words.joined(separator: "-") }
        let ids = [receiver.vendorID, receiver.productID].map { formatHex($0, digits: 4).dropFirst(2).lowercased() }
        return "device-" + ids.joined(separator: "-")
    }

    /// The profile and its file. It goes through the normal loader, so it follows every rule of the
    /// format, and its samples must give what was seen.
    public func make() throws -> (profile: Profile, data: Data) {
        let fileName = id + ".json"
        func failure(_ reason: String) -> ProfileError { ProfileError(file: fileName, path: "", reason: reason) }
        guard let battery = analysis.battery else { throw failure("no battery level was found") }
        let data = try JSONSerialization.data(withJSONObject: json(battery),
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let profile = try ProfileLoader().load(data: data, fileName: fileName)
        guard let parser = profile.connections.receiver.map(MessageParser.init) else { throw failure("it has no receiver") }
        for sample in profile.samples {
            guard case .battery(let level, let charging, let online) = parser.parse(sample.bytes),
                  sample.expect.battery == level.map(Expectation.Level.percent) ?? .unavailable,
                  sample.expect.charging ?? charging == charging, sample.expect.online ?? online == online
            else { throw failure("a sample does not fit the rules") }
        }
        return (profile, data)
    }

    private func json(_ battery: LearnAnalysis.Battery) -> [String: Any] {
        func match(_ vendorID: Int, _ productID: Int, _ product: String?) -> [String: Any] {
            var match: [String: Any] = ["vid": formatHex(vendorID, digits: 4), "pid": formatHex(productID, digits: 4)]
            if let product, !product.isEmpty { match["product"] = product }
            return match
        }
        var rule: [String: Any] = ["kind": "battery", "battery": Self.json(battery.format)]
        rule["when"] = Dictionary(uniqueKeysWithValues: battery.group.header.enumerated().map {
            ("\($0.offset)", formatHex(Int($0.element), digits: 2))
        })
        if let online = analysis.online { rule["online"] = ["byte": online.byte, "equals": 1] }
        if let charging = analysis.charging { rule["charging"] = ["byte": charging.byte, "equals": 1, "off": 0] }

        var receiverMatch = match(receiver.vendorID, receiver.productID, receiver.product)
        receiverMatch["usagePage"] = battery.group.interface.page
        receiverMatch["usage"] = battery.group.interface.usage
        var connections: [String: Any] = ["receiver": [
            "match": receiverMatch, "messages": [rule], "quirks": analysis.quirks.map(\.rawValue).sorted(),
        ] as [String: Any]]
        if let cable {
            connections["usb"] = ["match": match(cable.vendorID, cable.productID, cable.product), "whenPresent": "charging"]
        }
        if let bluetoothName, bluetoothName.unicodeScalars.count >= 3 {
            connections["bluetooth"] = ["match": ["nameContains": bluetoothName], "battery": "standard"] as [String: Any]
        }

        let samples: [[String: Any]] = analysis.examples.map { example in
            var expect: [String: Any] = ["battery": example.level ?? NSNull()]
            expect["charging"] = example.charging
            expect["online"] = example.online
            let hex = example.bytes.map { formatHex(Int($0), digits: 2).dropFirst(2).lowercased() }
            var sample: [String: Any] = ["connection": "receiver", "bytes": hex.joined(separator: " "), "expect": expect]
            sample["note"] = example.note
            return sample
        }
        return ["schema": Profile.supportedSchema, "id": id, "name": name, "brand": brand, "type": type.rawValue,
                "status": ProfileStatus.unverified.rawValue, "access": Access.readOnly.rawValue,
                "connections": connections, "samples": samples]
    }

    private static func json(_ format: BatteryFormat) -> [String: Any] {
        switch format {
        case .percent(let byte): return ["format": "percent", "byte": byte]
        case .steps(let byte, let max): return ["format": "steps", "byte": byte, "max": max]
        case .voltage(let low, let high, let curve):
            return ["format": "voltage", "bytes": [min(low, high), max(low, high)], "endian": low < high ? "little" : "big",
                    "curve": curve.map { [$0.millivolts, $0.percent] }]
        case .lookup(let byte, let map):
            return ["format": "lookup", "byte": byte,
                    "map": Dictionary(uniqueKeysWithValues: map.map { (formatHex(Int($0.key), digits: 2), $0.value) })]
        }
    }
}
