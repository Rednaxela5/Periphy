import XCTest
@testable import PeriphyCore

final class HIDPolicyTests: XCTestCase {
    /// An interface of the AJ179 dongle, by default its vendor interface.
    private func dongle(vendor: Int = 0x249A, product: Int = 0x5C2F, _ primary: (Int, Int) = (1, 0),
                        _ all: [(Int, Int)]? = nil) -> HIDInterface {
        HIDInterface(vendorID: vendor, productID: product, primary: .init(page: primary.0, usage: primary.1),
                     all: (all ?? [primary]).map { .init(page: $0.0, usage: $0.1) })
    }

    func testOnlyTheVendorInterfaceOfTheDongleMayBeOpened() throws {
        let match = try XCTUnwrap(aj179().connections.receiver?.match)
        XCTAssertTrue(HIDPolicy.mayOpen(dongle(), for: match))
        // The two other interfaces, with the usages the real dongle declares.
        XCTAssertFalse(HIDPolicy.mayOpen(dongle((1, 2), [(1, 2), (1, 1)]), for: match))
        XCTAssertFalse(HIDPolicy.mayOpen(dongle((1, 6), [(1, 6), (12, 1)]), for: match))
        // Another device.
        XCTAssertFalse(HIDPolicy.mayOpen(dongle(vendor: 0x046D), for: match))
        XCTAssertFalse(HIDPolicy.mayOpen(dongle(product: 0x5C30), for: match))
    }

    func testAnInterfaceThatAlsoCarriesInputIsRefused() throws {
        let match = try XCTUnwrap(aj179().connections.receiver?.match)
        for input in [(1, 2), (1, 4), (1, 5), (1, 6), (7, 1), (12, 1)] {
            XCTAssertFalse(HIDPolicy.mayOpen(dongle((1, 0), [(1, 0), input]), for: match), "\(input)")
        }
        XCTAssertFalse(HIDPolicy.mayOpen(dongle((1, 0), []), for: match), "unknown usages")
    }

    func testTheWiredMouseIsNeverOpened() throws {
        let match = try XCTUnwrap(aj179().connections.usb?.match)
        XCTAssertFalse(HIDPolicy.mayOpen(dongle(vendor: 0x248A, product: 0x5D2E), for: match))
    }
}
