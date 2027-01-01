import XCTest
@testable import InputKit

final class ScrollTests: XCTestCase {
    /// 跑完一次滚动，返回全部帧。ticks: [(时刻, 像素)]
    private func run(_ ticks: [(Double, Double)], hz: Double = 120, feel: ScrollFeel = .init()) -> [(t: Double, f: ScrollFrame)] {
        var e = ScrollEngine(), out: [(Double, ScrollFrame)] = [], i = 0, t = ticks[0].0
        while i < ticks.count || !e.isIdle {
            while i < ticks.count, ticks[i].0 <= t {
                out += e.input(x: 0, y: ScrollEngine.distance(ticks[i].1, feel), at: ticks[i].0).map { (t, $0) }; i += 1
            }
            out += e.frame(at: t, glide: feel.glide).map { (t, $0) }
            t += 1000 / hz
            if t > ticks.last!.0 + 10_000 { XCTFail("停不下来"); break }
        }
        return out
    }

    func testDistanceIsExactAndRefreshRateIndependent() {
        for hz in [60.0, 120, 144, 240] {
            XCTAssertEqual(run([(0, 1)], hz: hz).reduce(0) { $0 + $1.f.y }, 73, "\(hz)Hz")
            XCTAssertEqual(run([(0, -40), (30, -40)], hz: hz).reduce(0) { $0 + $1.f.y }, -584, "\(hz)Hz")
        }
    }

    func testPhasesFormValidGesture() {
        let f = run([(0, 20), (40, 30), (80, 40)]).map(\.f)
        XCTAssertEqual(f.first?.phase, .began)
        XCTAssertEqual(f.filter { $0.phase == .began }.count, 1)
        XCTAssertEqual(f.filter { $0.phase == .ended }.count, 1)
        XCTAssertEqual(f.filter { $0.momentum == .began }.count, 1)
        XCTAssertEqual(f.last?.momentum, .ended)
        let end = f.firstIndex { $0.phase == .ended }!, mo = f.firstIndex { $0.momentum == .began }!
        XCTAssertLessThan(end, mo)
        XCTAssertFalse(f.contains { $0.phase != .none && $0.momentum != .none })
    }

    func testScrollDuringMomentumStartsNewGesture() {
        let f = run([(0, 40), (400, 40)]).map(\.f)
        XCTAssertEqual(f.filter { $0.phase == .began }.count, 2)
        XCTAssertEqual(f.filter { $0.momentum == .began }.count, f.filter { $0.momentum == .ended }.count)
    }

    func testReverseTurnsImmediately() {
        let out = run([(0, 60), (50, -60)])
        XCTAssertFalse(out.contains { $0.t > 60 && $0.f.y > 0 })
    }

    func testAlwaysMovesForward() {
        for (_, f) in run([(0, 10), (100, 5), (150, 47)]) { XCTAssertGreaterThanOrEqual(f.y, 0) }
    }

    /// 用真实录音回放：同样的滚轮输入，逐帧对比 Mos 的累计位置。
    func testFeelMatchesRecordedMos() throws {
        let url = Bundle.module.url(forResource: "mos-reference", withExtension: "log", subdirectory: "Fixtures")!
        var input: [(Double, Double)] = [], mos: [(Double, Double)] = []
        for l in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            let p = l.split(separator: " ").map(String.init)
            guard p.count > 8, let t = Double(p[1]) else { continue }
            if p[0] == "H", p[2] == "c0" { input.append((t, -Double(p[7].dropFirst())! * 10)) }   // Mos 反转了方向
            if p[0] == "S", p[2] == "c1" { mos.append((t, Double(p[6].dropFirst())!)) }
        }
        var groups: [[(Double, Double)]] = []
        for i in input { if let l = groups.last?.last, i.0 - l.0 < 700 { groups[groups.count - 1].append(i) } else { groups.append([i]) } }
        var checked = 0
        for (k, g) in groups.enumerated() where Set(g.map { $0.1 > 0 }).count == 1 && g.count >= 5 {
            // 后面 1.5 秒内又滚了一次的不比：两次的输出混在一起，分不开。
            if k + 1 < groups.count, groups[k + 1][0].0 - g.last!.0 < 1500 { continue }
            let window = (g[0].0 - 1)...(g.last!.0 + 1500)
            let ref = mos.filter { window.contains($0.0) }, mine = run(g)
            let total = ref.reduce(0) { $0 + $1.1 }, myTotal = mine.reduce(0) { $0 + Double($1.f.y) }
            XCTAssertEqual(myTotal / total, 1, accuracy: 0.12, "总距离")   // Mos 每帧舍去小数，慢滚时少走约 10%，这里不学它
            var worst = 0.0
            for t in stride(from: g[0].0, through: g.last!.0 + 600, by: 20) {
                let a = ref.filter { $0.0 <= t }.reduce(0) { $0 + $1.1 }, b = mine.filter { $0.t <= t }.reduce(0) { $0 + Double($1.f.y) }
                worst = max(worst, abs(a - b) / abs(total))
            }
            print(String(format: "  对比 Mos：%d 格，总距离 %.0f / %.0f，途中最大偏差 %.1f%%", g.count, myTotal, total, worst * 100))
            XCTAssertLessThan(worst, 0.12)
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 5)
    }
}
