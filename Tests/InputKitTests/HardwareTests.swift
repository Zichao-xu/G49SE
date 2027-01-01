import XCTest
@testable import InputKit

final class HardwareTests: XCTestCase {
    func testKnownCodesFromVendorTable() {
        XCTAssertEqual(HardwareCode.bytes(.media(.volumeUp)), [0x30, 0xE9, 0])
        XCTAssertEqual(HardwareCode.bytes(.media(.playPause)), [0x30, 0xCD, 0])
        XCTAssertEqual(HardwareCode.bytes(.dpi(.loop)), [0x13, 3, 0])
        XCTAssertEqual(HardwareCode.bytes(.shortcut(key: 33, mods: .command)), [0x20, 8, 0x2F])
        XCTAssertEqual(HardwareCode.bytes(.shortcut(key: 30, mods: .command)), [0x20, 8, 0x30])
        XCTAssertEqual(HardwareCode.bytes(.shortcut(key: 21, mods: [.shift, .command])), [0x20, 0x0A, 0x21])
        XCTAssertEqual(HardwareCode.bytes(.shortcut(key: 44, mods: [])), [0x20, 0, 0x38])
        XCTAssertEqual(HardwareCode.bytes(.shortcut(key: 111, mods: [])), [0x20, 0, 0x45])
        XCTAssertEqual(HardwareCode.bytes(.shortcut(key: 126, mods: [])), [0x20, 0, 0x52])
        for a in [Action.open("/a"), .script("/b"), .scroll(.up), .mouse(3), .mouse(4)] { XCTAssertNil(HardwareCode.bytes(a)) }
    }

    func testDefaultsKeepMiddleAndDPIFactoryButFixSideKeys() {
        XCTAssertEqual(HardwareCode.table([]), [.middle: [0x10, 4, 0], .dpi: [0x13, 3, 0], .forward: [0x20, 8, 0x30], .back: [0x20, 8, 0x2F]])
    }

    func testSoftwareOnlyActionsAreRelayed() {
        let t = HardwareCode.table([.init(trigger: .init(.forward), action: .open("/a")), .init(trigger: .init(.back), action: .media(.mute)), .init(trigger: .init(.middle), action: .scroll(.up))])
        XCTAssertEqual(t[.forward], [0x20, 0, 0x6E])
        XCTAssertEqual(t[.back], [0x30, 0xE2, 0])
        XCTAssertEqual(t[.middle], [0x10, 4, 0])
    }

    func testModifierComboForcesSoftware() {
        let b: [Binding] = [.init(trigger: .init(.back), action: .media(.mute)), .init(trigger: .init(.back, .control), action: .media(.next))]
        XCTAssertNil(HardwareCode.stored(.back, b))
        XCTAssertEqual(HardwareCode.table(b)[.back], [0x20, 0, 0x6D])
    }
}
