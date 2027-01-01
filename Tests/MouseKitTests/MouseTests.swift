import XCTest
@testable import MouseKit

final class MouseTests: XCTestCase {
    func testFrameMatchesIndependentCapture() {
        // 第三方抓到的官方软件电量请求：04 1c 00 1a 02 …
        XCTAssertEqual(Array(Frame.make(.battery, length: 2)[0..<6]), [0x04, 0x1C, 0x00, 0x1A, 0x02, 0x00])
        XCTAssertEqual(Array(Frame.make(.ready)[0..<4]), [0x04, 0xAA, 0x00, 0xAA])
    }

    func testDPICodeRoundTripsAcrossWholeRange() {
        for d in stride(from: 50, through: 5000, by: 50) { XCTAssertEqual(DPI.value(DPI.code(d)), d) }
        for d in stride(from: 5100, through: 8000, by: 100) { XCTAssertEqual(DPI.value(DPI.code(d)), d) }
        XCTAssertEqual(DPI.code(1600), 0x1F)
        XCTAssertEqual(DPI.code(5100), 100)
        XCTAssertEqual(DPI.snap(0), 50); XCTAssertEqual(DPI.snap(99999), 8000); XCTAssertEqual(DPI.snap(5049), 5000)
    }

    func testReadsFactorySettings() throws {
        let s = try Mouse(link: SimulatedMouse()).load().settings
        XCTAssertEqual(s.stages, [400, 800, 1600, 2400, 4000])
        XCTAssertEqual(s.active, 2)
        XCTAssertEqual(s.polling, .hz1000)
    }

    func testWriteTouchesOnlyIntendedBytes() throws {
        let sim = SimulatedMouse(), m = Mouse(link: sim)
        let before = sim.config
        var s = try m.load().settings
        s.polling = .hz500; s.stages[1] = 1000
        XCTAssertEqual(try m.store(s).settings, s)
        XCTAssertEqual((0..<before.count).filter { before[$0] != sim.config[$0] }, [11, 25, 26, 27])
        XCTAssertEqual(Array(sim.config[25...28]), [19, 19, 0xE8, 0x03])
        XCTAssertEqual(sim.liveKeys, sim.factoryKeys)
        XCTAssertEqual(sim.config[3], 2, "灯光速度不能被当成回报率改掉")
    }

    func testNoChangeWritesNothing() throws {
        let sim = SimulatedMouse(), m = Mouse(link: sim)
        try m.store(m.load().settings)
        XCTAssertTrue(sim.writes.isEmpty)
    }

    func testSurvivesDroppedRepliesAndReportsSleep() throws {
        let sim = SimulatedMouse(), m = Mouse(link: sim)
        sim.drops = 2
        XCTAssertNoThrow(try m.load())
        sim.asleep = true
        XCTAssertThrowsError(try m.load()) { XCTAssertEqual($0 as? MouseError, .asleep) }
    }

    func testRefusesOtherMouseAndUnverifiedWrite() throws {
        let sim = SimulatedMouse(), m = Mouse(link: sim)
        var s = try m.load().settings; s.polling = .hz125
        sim.ignoresWrites = true
        XCTAssertThrowsError(try m.store(s)) { XCTAssertEqual($0 as? MouseError, .verifyFailed) }
        sim.header[10] = 0x33
        let n = sim.writes.count
        XCTAssertThrowsError(try m.store(s)) { XCTAssertEqual($0 as? MouseError, .wrongModel) }
        XCTAssertEqual(sim.writes.count, n)
    }

    func testRestoreIsByteExact() throws {
        let sim = SimulatedMouse(), m = Mouse(link: sim)
        let original = try m.load()
        var s = original.settings; s.stages[4] = 5000
        try m.store(s)
        XCTAssertEqual(try m.restore(original), original)
    }

    func testKeysStoreOnlyGivenSlotsAndRevert() throws {
        let sim = SimulatedMouse(), m = Mouse(link: sim)
        try m.storeKeys([.forward: [0x30, 0xE9, 0], .dpi: [0x20, 8, 4]])
        XCTAssertEqual((0..<sim.liveKeys.count).filter { sim.liveKeys[$0] != sim.factoryKeys[$0] }, [9, 10, 15, 16, 17])
        XCTAssertEqual(Array(sim.liveKeys[9..<12]), [0x30, 0xE9, 0])
        try m.storeKeys([:])
        XCTAssertEqual(sim.liveKeys, sim.factoryKeys)
        sim.header[10] = 0x33
        XCTAssertThrowsError(try m.storeKeys([:]))
    }

    func testLiftAndSteadyTouchTheirOwnBytes() throws {
        let sim = SimulatedMouse(), m = Mouse(link: sim), before = sim.config
        var s = try m.load().settings
        XCTAssertFalse(s.highLift); XCTAssertFalse(s.steady)
        s.highLift = true; s.steady = true
        XCTAssertEqual(try m.store(s).settings, s)
        XCTAssertEqual((0..<before.count).filter { before[$0] != sim.config[$0] }, [82, 84])
    }
}
