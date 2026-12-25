public enum DeviceEvent: Equatable, Sendable {
    /// `percent` is nil when the message holds a value outside the format's range.
    case battery(percent: Int?, charging: Bool, online: Bool)
    /// A battery message whose charging flag is neither on nor off.
    case unknownCharging(online: Bool)
    case dpi(dpi: Int, stage: Int?)
    case unknown
}

/// Turns raw receiver messages into events. It keeps no state and applies no quirks.
public struct MessageParser: Sendable {
    public let connection: ReceiverConnection

    public init(connection: ReceiverConnection) {
        self.connection = connection
    }

    /// The first rule that fits is used. Messages too short for their rule are `unknown`.
    public func parse(_ bytes: [UInt8]) -> DeviceEvent {
        func value(_ index: Int) -> Int? { bytes.indices.contains(index) ? Int(bytes[index]) : nil }

        func flag(_ field: FlagField?, default fallback: Bool) -> Bool? {
            guard let field else { return fallback }
            return value(field.byte).map { $0 == field.equals }
        }

        func number(_ field: NumberField) -> Int? {
            value(field.byte).map { ($0 >> field.shiftRight) * field.multiply + field.add }
        }

        switch connection.messages.first(where: { $0.when.fit(bytes) }) {
        case .battery(let rule):
            guard rule.battery.positions.allSatisfy(bytes.indices.contains),
                  let online = flag(rule.online, default: true) else { return .unknown }
            let percent = rule.battery.percent(in: bytes)
            guard let field = rule.charging else {
                return .battery(percent: percent, charging: false, online: online)
            }
            guard let status = value(field.byte) else { return .unknown }
            if percent != nil, let off = field.off, status != off, status != field.equals {
                return .unknownCharging(online: online)
            }
            return .battery(percent: percent, charging: status == field.equals, online: online)

        case .dpi(let rule):
            guard let dpi = number(rule.dpi) else { return .unknown }
            guard let stageField = rule.stage else { return .dpi(dpi: dpi, stage: nil) }
            guard let stage = number(stageField) else { return .unknown }
            return .dpi(dpi: dpi, stage: stage)

        case nil:
            return .unknown
        }
    }
}

extension BatteryFormat {
    var positions: [Int] {
        switch self {
        case .percent(let byte), .steps(let byte, _), .lookup(let byte, _): return [byte]
        case .voltage(let low, let high, _): return [low, high]
        }
    }

    /// The level from 0 to 100, or nil if the value is out of range.
    /// All `positions` must exist in `bytes`. Halves round up.
    func percent(in bytes: [UInt8]) -> Int? {
        switch self {
        case .percent(let byte):
            return bytes[byte] <= 100 ? Int(bytes[byte]) : nil
        case .steps(let byte, let max):
            let value = Int(bytes[byte])
            return value <= max ? (value * 200 + max) / (2 * max) : nil
        case .lookup(let byte, let map):
            return map[bytes[byte]]
        case .voltage(let low, let high, let curve):
            return Self.interpolate(Int(bytes[high]) << 8 | Int(bytes[low]), curve)
        }
    }

    private static func interpolate(_ millivolts: Int, _ curve: [CurvePoint]) -> Int? {
        guard let first = curve.first, let last = curve.last else { return nil }
        if millivolts <= first.millivolts { return first.percent }
        for (a, b) in zip(curve, curve.dropFirst()) where millivolts <= b.millivolts {
            let span = b.millivolts - a.millivolts
            let rise = (millivolts - a.millivolts) * (b.percent - a.percent)
            return a.percent + (2 * rise + span) / (2 * span)
        }
        return last.percent
    }
}
