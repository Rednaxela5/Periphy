import XCTest
@testable import PeriphyCore

final class ProfileShareTests: XCTestCase {
    private func share(_ profile: Profile, name: String? = nil, notes: String = "", published: [Profile] = []) throws -> ProfileShare {
        try ProfileShare(profile: profile, name: name ?? profile.name, brand: profile.brand, notes: notes,
                         appVersion: "0.1.0", systemVersion: "26.1", published: published)
    }

    private func query(_ link: ProfileShare.Link) throws -> [String: String] {
        let items = try XCTUnwrap(URLComponents(url: link.url, resolvingAgainstBaseURL: false)?.queryItems)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    /// The `id` of every field in an issue form.
    private func formIDs(_ name: String) throws -> Set<String> {
        let file = Folders.profiles.appendingPathComponent("../.github/ISSUE_TEMPLATE/\(name)")
        return Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            .filter { $0.hasPrefix("    id: ") }.map { String($0.dropFirst(8)) })
    }

    func testOnlyTheListedThingsAreShared() throws {
        let share = try share(try aj179(), notes: " Works well \n")
        XCTAssertEqual(share.fields.map(\.id), ["device-name", "device-type", "modes", "profile", "app-version", "notes"])
        XCTAssertEqual(share.fields.map(\.value).enumerated().filter { $0.offset != 3 }.map(\.element),
                       ["AJAZZ AJ179 V2 MAX", "Mouse", "2.4GHz, Bluetooth, cable", "Periphy 0.1.0, macOS 26.1", "Works well"])
        // The profile text is the profile and nothing more.
        let text = try XCTUnwrap(share.fields.first { $0.id == "profile" }?.value)
        XCTAssertEqual(try ProfileLoader().load(data: Data(text.utf8), fileName: "ajazz-aj179-v2-max.json"), try aj179())
        XCTAssertEqual(share.summary, [
            "Mouse, 2.4GHz, Bluetooth, cable", "Receiver 249A:5C2F “Wireless-Receiver”", "Cable 248A:5D2E “AJAZZ AJ179 V2 MAX”",
            "Bluetooth name “AJ179”", "Battery in byte 2, percent, charging in byte 3, sleep in byte 1", "7 sample messages",
            "Periphy 0.1.0, macOS 26.1",
        ])
    }

    func testTheLinkFillsInTheForm() throws {
        let share = try share(try aj179(), notes: "50% & more? #1 + ünïcode")
        let link = try share.newDeviceLink(repository: "Owner/Repo")
        XCTAssertNil(link.clipboard)
        XCTAssertTrue(link.url.absoluteString.hasPrefix("https://github.com/Owner/Repo/issues/new?template=new-device.yml&title="))
        XCTAssertLessThanOrEqual(link.url.absoluteString.count, ProfileShare.maxLinkLength)
        XCTAssertFalse(link.url.absoluteString.contains("+"), "a plus would arrive as a space")
        let query = try query(link)
        for field in share.fields where field.id != "profile" { XCTAssertEqual(query[field.id], field.value) }
        let text = try XCTUnwrap(query["profile"])
        XCTAssertTrue(text.contains("\n"), "still in lines")
        XCTAssertEqual(try ProfileLoader().load(data: Data(text.utf8), fileName: "ajazz-aj179-v2-max.json"), share.profile)
        XCTAssertEqual(query["title"], "New device: AJAZZ AJ179 V2 MAX")
        XCTAssertTrue(Set(share.fields.map(\.id)).isSubset(of: try formIDs("new-device.yml")))
    }

    /// The AJ179 profile with this many extra samples.
    private func long(_ samples: Int) throws -> Profile {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(try aj179())) as? [String: Any])
        let hex = Array(repeating: "00", count: 28).joined(separator: " ")
        json["samples"] = (0..<samples).map { index -> [String: Any] in
            ["connection": "receiver", "bytes": String(format: "c0 01 %02x 00 ", index % 100) + hex, "expect": ["battery": index % 100]]
        }
        return try ProfileLoader().load(data: JSONSerialization.data(withJSONObject: json), fileName: "ajazz-aj179-v2-max.json")
    }

    func testLongProfiles() throws {
        var sawCompact = false, sawClipboard = false
        for count in 1...60 {
            let share = try share(try long(count))
            let full = try XCTUnwrap(share.fields.first { $0.id == "profile" }?.value)
            for link in [try share.newDeviceLink(repository: "o/r"), try share.emailLink(to: "a@b.example")] {
                XCTAssertLessThanOrEqual(link.url.absoluteString.count, ProfileShare.maxLinkLength)
                if let clipboard = link.clipboard {
                    XCTAssertEqual(clipboard, full)
                    XCTAssertTrue(try query(link).values.contains { $0.contains("Cmd+V") })
                    sawClipboard = true
                }
            }
            let query = try query(try share.newDeviceLink(repository: "o/r"))
            if query["profile"] != full, let text = query["profile"], text.hasPrefix("{") {
                XCTAssertEqual(try ProfileLoader().load(data: Data(text.utf8), fileName: "ajazz-aj179-v2-max.json"), share.profile)
                sawCompact = true
            }
        }
        XCTAssertTrue(sawCompact && sawClipboard)
    }

    func testEvenTheLongestTextsFit() throws {
        let endless = String(repeating: "鼠标👩‍👩‍👧‍👦", count: 5000)
        let share = try share(try long(60), name: endless, notes: endless)
        for link in [try share.newDeviceLink(repository: "o/r"), try share.emailLink(to: "a@b.example")] {
            XCTAssertLessThanOrEqual(link.url.absoluteString.count, ProfileShare.maxLinkLength)
        }
    }

    func testEmail() throws {
        let share = try share(try aj179())
        let link = try share.emailLink(to: "someone@example.com")
        XCTAssertTrue(link.url.absoluteString.hasPrefix("mailto:someone@example.com?subject="))
        let query = try query(link)
        XCTAssertEqual(query["subject"], "Periphy profile: AJAZZ AJ179 V2 MAX")
        let body = try XCTUnwrap(query["body"])
        XCTAssertTrue(body.contains("Type: Mouse\r\n\r\nModes: "))
        for field in share.fields where field.id != "profile" { XCTAssertTrue(body.contains(field.value), field.id) }
        let start = try XCTUnwrap(body.firstIndex(of: "{")), end = try XCTUnwrap(body.lastIndex(of: "}"))
        let text = String(body[start...end])
        XCTAssertEqual(try ProfileLoader().load(data: Data(text.utf8), fileName: "ajazz-aj179-v2-max.json"), share.profile)
    }

    func testAnotherNameReplacesTheOldOneEverywhere() throws {
        var text = try aj179().text(pretty: false).replacingOccurrences(of: "\"name\":\"AJAZZ AJ179 V2 MAX\"", with: "\"name\":\"Sam's Mouse\"")
        text = text.replacingOccurrences(of: "\"id\":\"ajazz-aj179-v2-max\"", with: "\"id\":\"sams-mouse\"")
        let mine = try ProfileLoader().load(data: Data(text.utf8), fileName: "sams-mouse.json")
        let share = try share(mine, name: "AJAZZ AJ179")
        XCTAssertEqual(share.profile.id, "ajazz-aj179")
        for link in [try share.newDeviceLink(repository: "o/r"), try share.emailLink(to: "a@b.example")] {
            XCTAssertFalse(try query(link).values.contains { $0.contains("Sam's") || $0.contains("sams-") })
        }
        XCTAssertThrowsError(try self.share(mine, name: "  "), "a name is needed")
    }

    func testAKnownDeviceIsConfirmed() throws {
        let known = try loadAll(Folders.profiles)
        let share = try share(try aj179(), name: "ajazz aj179 v2 max", notes: "Fine", published: known)
        XCTAssertEqual(share.published?.id, "ajazz-aj179-v2-max")
        let link = try XCTUnwrap(share.confirmLink(repository: "Owner/Repo"))
        XCTAssertEqual(try query(link), ["template": "confirm-device.yml", "title": "Confirm: AJAZZ AJ179 V2 MAX",
                                         "profile-id": "ajazz-aj179-v2-max", "app-version": "Periphy 0.1.0, macOS 26.1", "notes": "Fine"])
        XCTAssertTrue(Set(share.confirmation.map(\.id)).isSubset(of: try formIDs("confirm-device.yml")))

        // Another name is another product, even with the same receiver.
        let other = try self.share(try aj179(), name: "Other Mouse", published: known)
        XCTAssertNil(other.published)
        XCTAssertNil(other.confirmLink(repository: "Owner/Repo"))
        XCTAssertEqual(other.confirmation, [])
    }

    func testTheSameNameWithOtherIDsIsNew() throws {
        let text = try aj179().text(pretty: false).replacingOccurrences(of: "0x5C2F", with: "0x0001")
        let other = try ProfileLoader().load(data: Data(text.utf8), fileName: "ajazz-aj179-v2-max.json")
        XCTAssertNil(try share(other, published: [try aj179()]).published)
    }
}
