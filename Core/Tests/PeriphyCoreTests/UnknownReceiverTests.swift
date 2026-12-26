import XCTest
@testable import PeriphyCore

final class UnknownReceiverTests: XCTestCase {
    private func item(_ vendorID: Int, _ productID: Int, _ usages: [(Int, Int)], _ product: String?, _ maker: String? = nil,
                      location: Int = 1) -> USBInterface {
        let usages = usages.map { HIDUsage(page: $0.0, usage: $0.1) }
        return USBInterface(interface: .init(vendorID: vendorID, productID: productID, primary: usages[0], all: usages),
                            product: product, manufacturer: maker, locationID: location)
    }

    /// The AJ179 dongle as macOS lists it.
    private var dongle: [USBInterface] {
        [item(0x249A, 0x5C2F, [(1, 2), (1, 1)], "Wireless-Receiver", "XCTECH"),
         item(0x249A, 0x5C2F, [(1, 6), (12, 1)], "Wireless-Receiver", "XCTECH"),
         item(0x249A, 0x5C2F, [(1, 0)], "Wireless-Receiver", "XCTECH")]
    }

    func testOnlyPureVendorInterfacesMayBeLearned() {
        func mayLearn(_ usages: [(Int, Int)]) -> Bool { HIDPolicy.mayLearn(item(1, 1, usages, nil).interface) }
        XCTAssertTrue(mayLearn([(1, 0)]))
        XCTAssertTrue(mayLearn([(0xFF00, 1)]))
        XCTAssertTrue(mayLearn([(0xFF7A, 1), (0xFF7A, 2)]))
        for input in [(1, 1), (1, 2), (1, 4), (1, 5), (1, 6), (1, 7), (1, 0x80), (7, 1), (12, 1), (13, 5), (0xFEFF, 1)] {
            XCTAssertFalse(mayLearn([input]), "\(input)")
            XCTAssertFalse(mayLearn([(0xFF00, 1), input]), "\(input) next to vendor data")
            XCTAssertFalse(mayLearn([input, (0xFF00, 1)]), "\(input) with vendor data")
        }
        XCTAssertFalse(HIDPolicy.mayLearn(.init(vendorID: 1, productID: 1, primary: .init(page: 0xFF00, usage: 1), all: [])))
    }

    func testTheAJ179DongleIsUnknownOnlyWithoutItsProfile() throws {
        let found = UnknownReceiver.find(in: dongle, profiles: [])
        XCTAssertEqual(found.map(\.name), ["Wireless-Receiver"])
        XCTAssertEqual(found.first?.suggestedType, .mouse)
        XCTAssertTrue(dongle.allSatisfy { found[0].owns($0) })
        XCTAssertEqual(UnknownReceiver.find(in: dongle, profiles: [try aj179()]), [])
        // The wired mouse has a vendor interface as well.
        let wired = [item(0x248A, 0x5D2E, [(1, 0)], "AJAZZ AJ179 V2 MAX")]
        XCTAssertEqual(UnknownReceiver.find(in: wired, profiles: [try aj179()]), [])
        XCTAssertEqual(UnknownReceiver.find(in: wired, profiles: []).count, 1)
    }

    /// The other devices on the Mac this was written on.
    func testDevicesThatAreNotOffered() throws {
        let others = [
            item(0x0C76, 0x1710, [(12, 1)], "USB PnP Audio Device"),
            item(0x258A, 0x0059, [(1, 6)], "RK Bluetooth Keyboar", "SINO WEALTH"),
            item(0x258A, 0x0059, [(1, 0x80), (12, 1), (0xFF00, 1), (1, 6)], "RK Bluetooth Keyboar", "SINO WEALTH"),
            item(0x3537, 0x2106, [(0xFF7A, 1), (0xFF7A, 2)], nil, "Zikway"),
            item(0x05AC, 0, [(0xFF00, 15)], "Keyboard Backlight"),
            item(0x1234, 0x0001, [(1, 5)], "Gamepad", location: 2),
            item(0x1234, 0x0001, [(0xFF00, 1)], "Gamepad", location: 2),
        ]
        XCTAssertEqual(UnknownReceiver.find(in: others, profiles: try loadAll(Folders.profiles)), [])
    }

    func testTwoReceiversAndTypes() {
        let found = UnknownReceiver.find(in: [
            item(1, 1, [(0xFF00, 1)], "B", location: 1), item(1, 1, [(0xFF00, 1)], "B", location: 2),
            item(2, 1, [(1, 6)], "Keys"), item(2, 1, [(0xFF00, 1)], "Keys"),
            item(3, 1, [(12, 1)], "Audio"), item(3, 1, [(0xFF00, 1)], "Audio"),
        ], profiles: [])
        XCTAssertEqual(found.map(\.name), ["Audio", "B", "B", "Keys"])
        XCTAssertEqual(found.map(\.suggestedType), [.headset, .other, .other, .keyboard])
        XCTAssertEqual(Set(found.map(\.id)).count, 4)
    }

    func testReportNumbers() {
        XCTAssertFalse(ReportDescriptor.usesReportIDs([]))
        XCTAssertTrue(ReportDescriptor.usesReportIDs([0x06, 0x00, 0xFF, 0x09, 0x01, 0xA1, 0x01, 0x85, 0x03]))
        // 0x85 as the value of another item, and inside a long item.
        XCTAssertFalse(ReportDescriptor.usesReportIDs([0x09, 0x85, 0xA1, 0x01, 0x27, 0x85, 0x85, 0, 0, 0xC0]))
        XCTAssertFalse(ReportDescriptor.usesReportIDs([0xFE, 0x02, 0x10, 0x85, 0x01, 0xC0]))
        XCTAssertFalse(ReportDescriptor.usesReportIDs([0xFE]))
    }
}
