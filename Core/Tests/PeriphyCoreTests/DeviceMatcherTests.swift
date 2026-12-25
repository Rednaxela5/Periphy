import XCTest
@testable import PeriphyCore

final class DeviceMatcherTests: XCTestCase {
    private func receiver(_ id: String, product: String?) throws -> Profile {
        let name = product.map { "\"product\": \"\($0)\"," } ?? ""
        return try makeProfile(id: id, connections: """
        {"receiver": {"match": {"vid": "0x249A", "pid": "0x5C2F", \(name) "usagePage": 1, "usage": 0},
          "messages": [{"kind": "battery", "when": {"0": "0xC0"}, "battery": {"format": "percent", "byte": 1}}]}}
        """)
    }

    private let dongle = DeviceDescription(connection: .receiver, vendorID: 0x249A, productID: 0x5C2F,
                                           usagePage: 1, usage: 0, name: "Wireless-Receiver")

    private func ids(_ profiles: [Profile], _ device: DeviceDescription) -> [String] {
        DeviceMatcher(profiles: profiles).matches(for: device).map(\.id)
    }

    func testExactMatchOnEveryAJ179Connection() throws {
        let profiles = [try aj179()]
        XCTAssertEqual(ids(profiles, dongle), ["ajazz-aj179-v2-max"])
        XCTAssertEqual(ids(profiles, .init(connection: .usb, vendorID: 0x248A, productID: 0x5D2E,
                                           usagePage: 1, usage: 0, name: "AJAZZ AJ179 V2 MAX")), ["ajazz-aj179-v2-max"])
        XCTAssertEqual(ids(profiles, .init(connection: .bluetooth, name: "AJ179 V2 MAX")), ["ajazz-aj179-v2-max"])
    }

    func testNoMatchWhenAnyPartDiffers() throws {
        let profiles = [try aj179()]
        var device = dongle; device.vendorID = 0x249B
        XCTAssertEqual(ids(profiles, device), [])
        device = dongle; device.productID = 0x5C30
        XCTAssertEqual(ids(profiles, device), [])
        device = dongle; device.usage = 2
        XCTAssertEqual(ids(profiles, device), [], "the dongle's mouse interface")
        device = dongle; device.usage = 6
        XCTAssertEqual(ids(profiles, device), [], "the dongle's keyboard interface")
        device = dongle; device.usagePage = nil; device.usage = nil
        XCTAssertEqual(ids(profiles, device), [], "interface not known")
        device = dongle; device.connection = .usb
        XCTAssertEqual(ids(profiles, device), [], "IDs belong to another connection")
        device = dongle; device.name = "Another Receiver"
        XCTAssertEqual(ids(profiles, device), [])
        XCTAssertEqual(ids(profiles, .init(connection: .bluetooth, name: "MX Master")), [])
        XCTAssertEqual(ids(profiles, .init(connection: .bluetooth)), [])
    }

    func testNarrowsByName() throws {
        let profiles = [try receiver("mouse-a", product: "Receiver A"), try receiver("mouse-b", product: "Receiver B"),
                        try receiver("mouse-c", product: nil)]
        var device = dongle
        device.name = " receiver a "
        XCTAssertEqual(ids(profiles, device), ["mouse-a"], "case and outer spaces do not matter")
        device.name = "Receiver D"
        XCTAssertEqual(ids(profiles, device), ["mouse-c"], "only the profile without a product name is left")
        device.name = nil
        XCTAssertEqual(ids(profiles, device), ["mouse-a", "mouse-b", "mouse-c"])
    }

    func testTheManufacturerMustFitIfTheProfileNamesOne() throws {
        let profiles = try loadAll(Folders.profiles)
        var device = DeviceDescription(connection: .receiver, vendorID: 0x057E, productID: 0x2009,
                                       usagePage: 1, usage: 4, name: "Pro Controller", manufacturer: "zikway ")
        XCTAssertEqual(ids(profiles, device), ["gamesir-nova-lite"])
        device.manufacturer = "Nintendo Co., Ltd."
        XCTAssertEqual(ids(profiles, device), [])
        device.manufacturer = nil
        XCTAssertEqual(ids(profiles, device), [])
        var mouse = dongle; mouse.manufacturer = "Anyone"
        XCTAssertEqual(ids(profiles, mouse), ["ajazz-aj179-v2-max"], "the profile names none")
    }

    func testReturnsBothProfilesThatShareIDsAndName() throws {
        let profiles = [try receiver("mouse-a", product: "Wireless-Receiver"), try receiver("mouse-b", product: "Wireless-Receiver")]
        XCTAssertEqual(ids(profiles, dongle), ["mouse-a", "mouse-b"])
    }
}
