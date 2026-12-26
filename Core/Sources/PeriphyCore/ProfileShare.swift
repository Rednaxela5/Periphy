import Foundation

/// A profile ready to be shared, with exactly the texts that go into the issue or the email.
/// It is made from the profile alone, so nothing from the settings can end up in it.
public struct ProfileShare: Sendable {
    /// One field of `.github/ISSUE_TEMPLATE/new-device.yml` or `confirm-device.yml`.
    public struct Field: Equatable, Sendable {
        /// The `id` in the form.
        public let id: String
        public let label: String
        public let value: String
    }

    /// Something to open, and what has to be pasted there if it did not fit.
    public struct Link: Equatable, Sendable {
        public let url: URL
        public let clipboard: String?
    }

    /// Longer links can be refused by GitHub or cut off by a mail app.
    public static let maxLinkLength = 7000
    static let maxNotesBytes = 1200
    static let maxNameBytes = 150

    public let profile: Profile
    /// The published profile for the same device, if there is one.
    public let published: Profile?
    /// Everything that is shared for a new device.
    public let fields: [Field]
    /// Everything that is shared to confirm the published profile.
    public let confirmation: [Field]

    /// `name` and `brand` replace those in the profile. `published` are the official profiles.
    public init(profile original: Profile, name: String, brand: String, notes: String, appVersion: String,
                systemVersion: String, published: [Profile]) throws {
        let name = Self.cut(name, Self.maxNameBytes), brand = Self.cut(brand, Self.maxNameBytes)
        profile = try original.renamed(name: name, brand: brand)
        let versions = "Periphy \(appVersion), macOS \(systemVersion)"
        let notes = Self.cut(notes, Self.maxNotesBytes)
        let match = published.first { [profile] in $0.hasSameIDsAndName(as: profile) }
        self.published = match

        let extra = notes.isEmpty ? [] : [Field(id: "notes", label: "Notes", value: notes)]
        fields = [
            Field(id: "device-name", label: "Device name", value: profile.name),
            Field(id: "device-type", label: "Type", value: profile.type.title),
            Field(id: "modes", label: "Modes", value: profile.modes),
            Field(id: "profile", label: "Profile", value: try profile.text(pretty: true)),
            Field(id: "app-version", label: "Periphy and macOS version", value: versions),
        ] + extra
        confirmation = match.map { match in
            [Field(id: "profile-id", label: "Profile ID", value: match.id),
             Field(id: "app-version", label: "Periphy and macOS version", value: versions)] + extra
        } ?? []
    }

    // MARK: Links

    /// The filled in "New device" form of a repository such as "owner/name".
    public func newDeviceLink(repository: String) throws -> Link {
        for text in try profileTexts() {
            let url = Self.issue(repository, form: "new-device.yml", title: "New device: \(profile.name)", fields(profile: text))
            if url.absoluteString.count <= Self.maxLinkLength { return Link(url: url, clipboard: nil) }
        }
        let note = "Replace this line with the profile. It is on your clipboard, so press Cmd+V."
        return Link(url: Self.issue(repository, form: "new-device.yml", title: "New device: \(profile.name)", fields(profile: note)),
                    clipboard: value("profile"))
    }

    /// The filled in "Confirm a device" form. Nil if there is no published profile to confirm.
    public func confirmLink(repository: String) -> Link? {
        published.map {
            Link(url: Self.issue(repository, form: "confirm-device.yml", title: "Confirm: \($0.name)", confirmation), clipboard: nil)
        }
    }

    /// An email with the same fields. The person sends it from their own mail app.
    public func emailLink(to address: String) throws -> Link {
        func link(_ fields: [Field]) -> URL {
            let body = fields.map { $0.id == "profile" ? "\($0.label):\n\($0.value)" : "\($0.label): \($0.value)" }
            return URL(string: "mailto:\(address)?subject=\(Self.encode("Periphy profile: \(profile.name)"))&body="
                // Mail wants both characters at the end of a line.
                + Self.encode(body.joined(separator: "\n\n").replacingOccurrences(of: "\n", with: "\r\n")))!
        }
        for text in try profileTexts() {
            let url = link(fields(profile: text))
            if url.absoluteString.count <= Self.maxLinkLength { return Link(url: url, clipboard: nil) }
        }
        return Link(url: link(fields(profile: "(Paste the profile here. It is on your clipboard, so press Cmd+V.)")),
                    clipboard: value("profile"))
    }

    /// The same profile, each time shorter. A space takes three characters in a link, so the indentation
    /// goes first, then the line breaks.
    private func profileTexts() throws -> [String] {
        let lines = value("profile").split(separator: "\n").map { $0.drop { $0 == " " } }
        return [value("profile"), lines.joined(separator: "\n"), try profile.text(pretty: false)]
    }

    private func value(_ id: String) -> String { fields.first { $0.id == id }?.value ?? "" }

    private func fields(profile text: String) -> [Field] {
        fields.map { $0.id == "profile" ? Field(id: $0.id, label: $0.label, value: text) : $0 }
    }

    private static func issue(_ repository: String, form: String, title: String, _ fields: [Field]) -> URL {
        let query = [("template", form), ("title", title)] + fields.map { ($0.id, $0.value) }
        return URL(string: "https://github.com/\(repository)/issues/new?"
            + query.map { "\($0.0)=\(encode($0.1))" }.joined(separator: "&"))!
    }

    /// Everything but the characters that never mean anything in a link.
    static func encode(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    /// Trims the text and cuts it between characters.
    private static func cut(_ text: String, _ maxBytes: Int) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.utf8.count > maxBytes { text.removeLast() }
        return text
    }

    // MARK: Preview

    /// The profile in plain words. The full text is in `fields`.
    public var summary: [String] {
        func ids(_ match: HIDMatch) -> String {
            [match.vendorID, match.productID].map { String(formatHex($0, digits: 4).dropFirst(2)) }.joined(separator: ":")
                + (match.product.map { " “\($0)”" } ?? "")
        }
        var lines = ["\(profile.type.title), \(profile.modes)"]
        if let receiver = profile.connections.receiver { lines.append("Receiver \(ids(receiver.match))") }
        if let usb = profile.connections.usb { lines.append("Cable \(ids(usb.match))") }
        if let bluetooth = profile.connections.bluetooth { lines.append("Bluetooth name “\(bluetooth.match.nameContains)”") }
        for case .battery(let rule) in profile.connections.receiver?.messages ?? [] {
            var parts = ["Battery in " + rule.battery.place]
            if let charging = rule.charging { parts.append("charging in byte \(charging.byte)") }
            if let online = rule.online { parts.append("sleep in byte \(online.byte)") }
            lines.append(parts.joined(separator: ", "))
        }
        if !profile.samples.isEmpty {
            lines.append(profile.samples.count == 1 ? "1 sample message" : "\(profile.samples.count) sample messages")
        }
        return lines + [value("app-version")]
    }
}

extension DeviceType {
    /// For the start of a line.
    public var title: String {
        switch self {
        case .controller: return "Game controller"
        case .other: return "Other"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
}

extension BatteryFormat {
    /// Such as "byte 2, percent".
    var place: String {
        switch self {
        case .percent(let byte): return "byte \(byte), percent"
        case .voltage(let low, let high, _): return "bytes \(min(low, high)) and \(max(low, high)), voltage"
        case .steps(let byte, let max): return "byte \(byte), \(max) steps"
        case .lookup(let byte, _): return "byte \(byte), codes"
        }
    }
}

extension Profile {
    var modes: String {
        [connections.receiver.map { _ in "2.4GHz" }, connections.bluetooth.map { _ in "Bluetooth" }, connections.usb.map { _ in "cable" }]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// Whether both describe the same product. Many products share a receiver, so the name counts too.
    func hasSameIDsAndName(as other: Profile) -> Bool {
        guard name.lowercased() == other.name.lowercased() else { return false }
        let pairs = [(connections.receiver?.match, other.connections.receiver?.match),
                     (connections.usb?.match, other.connections.usb?.match)].compactMap { a, b in a.flatMap { a in b.map { (a, $0) } } }
        if pairs.isEmpty {
            guard let mine = connections.bluetooth?.match, let theirs = other.connections.bluetooth?.match else { return false }
            return mine.nameContains.lowercased() == theirs.nameContains.lowercased()
        }
        return pairs.allSatisfy { $0.vendorID == $1.vendorID && $0.productID == $1.productID }
    }

    /// The same profile under another name, with an ID to match. Goes through the normal loader.
    func renamed(name: String, brand: String) throws -> Profile {
        if name == self.name, brand == self.brand { return self }
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? [String: Any] ?? [:]
        let id = name == self.name ? self.id : Self.makeID(name: name, match: connections.receiver?.match ?? connections.usb?.match)
        json["name"] = name
        json["brand"] = brand
        json["id"] = id
        return try ProfileLoader().load(data: JSONSerialization.data(withJSONObject: json), fileName: id + ".json")
    }

    func text(pretty: Bool) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted] : [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    /// The name as lowercase words. The IDs if the name has no such letters.
    static func makeID(name: String, match: HIDMatch?) -> String {
        makeID(name: name, vendorID: match?.vendorID ?? 0, productID: match?.productID ?? 0)
    }

    static func makeID(name: String, vendorID: Int, productID: Int) -> String {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        // "Sam's Mouse" becomes sams-mouse.
        let words = plain.lowercased().filter { !"'’".contains($0) }.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        if !words.isEmpty { return words.joined(separator: "-") }
        return "device-" + [vendorID, productID].map { formatHex($0, digits: 4).dropFirst(2).lowercased() }.joined(separator: "-")
    }
}
