/// A coding key for any string, used to spot keys the format does not know.
struct AnyKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ string: String) { stringValue = string; intValue = nil }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { stringValue = "\(intValue)"; self.intValue = intValue }
}

extension Decoder {
    /// Like `container(keyedBy:)`, but rejects unknown keys and null values.
    /// `JSONDecoder` ignores both by default, while the JSON Schema does not.
    func strictContainer<Key: CodingKey & CaseIterable>(
        _ type: Key.Type, nullable: Set<String> = []
    ) throws -> KeyedDecodingContainer<Key> {
        let all = try container(keyedBy: AnyKey.self)
        let known = Set(Key.allCases.map(\.stringValue))
        for key in all.allKeys.sorted(by: { $0.stringValue < $1.stringValue }) {
            guard known.contains(key.stringValue) else {
                throw invalid("unknown key", at: key)
            }
            if !nullable.contains(key.stringValue), try all.decodeNil(forKey: key) {
                throw invalid("must not be null", at: key)
            }
        }
        return try container(keyedBy: type)
    }

    func invalid(_ reason: String, at key: CodingKey? = nil) -> DecodingError {
        let path = codingPath + (key.map { [$0] } ?? [])
        return .dataCorrupted(.init(codingPath: path, debugDescription: reason))
    }

    func check(_ condition: Bool, _ reason: @autoclosure () -> String, at key: CodingKey? = nil) throws {
        if !condition { throw invalid(reason(), at: key) }
    }
}

/// Parses "0x" followed by exactly `digits` uppercase hex digits.
func parseHex(_ text: String, digits: Int) -> Int? {
    guard text.hasPrefix("0x") else { return nil }
    let body = text.dropFirst(2)
    guard body.utf8.count == digits,
          body.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) })
    else { return nil }
    return Int(body, radix: 16)
}

func formatHex(_ value: Int, digits: Int) -> String {
    let body = String(value, radix: 16, uppercase: true)
    return "0x" + String(repeating: "0", count: max(0, digits - body.count)) + body
}
