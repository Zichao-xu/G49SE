import XCTest
@testable import InputKit

final class PrefsTests: XCTestCase {
    func testAppRuleIsIndependentOfGlobalSwitches() {
        var p = Prefs(); p.scroll.smoothVertical = false
        var own = ScrollPrefs(); own.reverseVertical = false
        p.apps = [AppRule(bundleID: "a", name: "A", scroll: own)]
        XCTAssertEqual(p.scroll(for: "a"), own)
        XCTAssertEqual(p.scroll(for: "b"), p.scroll)
        XCTAssertEqual(p.scroll(for: nil), p.scroll)
    }

    func testStoreRoundTripsAndKeepsDamagedFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PrefsStore(url: dir.appendingPathComponent("settings.json"))
        XCTAssertEqual(store.load(), Prefs())
        var p = Prefs()
        p.scroll.boost = .modifier(.option); p.scroll.feel.glide = 210
        let all: [Action] = [.shortcut(key: 1, mods: [.command, .shift]), .mouse(2), .scroll(.left), .system(.showDesktop), .media(.mute), .open("/a"), .script("/b"), .nothing]
        p.bindings = all.map { Binding(trigger: Trigger(.button(4), .control), action: $0) }
        try store.save(p)
        XCTAssertEqual(store.load(), p)
        try Data("坏".utf8).write(to: store.url)
        XCTAssertEqual(store.load(), Prefs())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("damaged") }.count, 1)
    }

    func testModifierFlagsRoundTrip() {
        for r in UInt8(0)...15 { XCTAssertEqual(Mods(Mods(rawValue: r).flags).rawValue, r) }
    }
}
