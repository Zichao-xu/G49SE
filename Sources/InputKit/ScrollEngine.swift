import Foundation

/// 滚动手感。默认值来自 2027-01-02 对 Mos（步长 10 / 增益 7.66 / 持续 4.73）输出曲线的实测拟合。
public struct ScrollFeel: Equatable, Codable {
    /// 一格至少算多少像素。慢慢拨一格也能走出可见的距离。
    public var step: Double = 10
    /// 距离倍数。Mos 每帧舍去小数，实际只走到名义值的约 95%，这里取实测后的等效值。
    public var gain: Double = 7.3
    /// 滑行时间常数（毫秒）：停手后每过这么久，剩余距离减到约三分之一。
    public var glide: Double = 170
    public init() {}

    public static let stepRange = 1.0...100.0
    public static let gainRange = 1.0...20.0
    public static let glideRange = 40.0...500.0
    /// 起步柔化占滑行时间的比例（实测 38 / 170）。
    static let easeRatio = 0.22
}

public enum ScrollPhase: Int64 { case none = 0, began = 1, changed = 2, ended = 4 }
public enum MomentumPhase: Int64 { case none = 0, began = 1, changed = 2, ended = 3 }

public struct ScrollFrame: Equatable {
    public var x = 0, y = 0
    public var phase = ScrollPhase.none
    public var momentum = MomentumPhase.none
}

/// 一个方向上的平滑：目标距离 → 追赶 → 柔化。按真实时间推进，与刷新率无关；小数累积，总距离一像素不差。
struct GlideAxis {
    private(set) var remaining = 0.0   // 还没被追上的距离
    private var easing = 0.0           // 已追上、还没输出的距离
    private var fraction = 0.0

    var pending: Double { remaining + easing + fraction }

    mutating func push(_ distance: Double) {
        // 反向拨动立刻掉头，不等旧方向滑完。
        if distance * pending < 0 { self = GlideAxis() }
        remaining += distance
    }

    mutating func advance(_ dt: Double, glide: Double) -> Int {
        let chase = remaining * (1 - exp(-dt / glide))
        remaining -= chase
        easing += chase
        let out = easing * (1 - exp(-dt / (glide * ScrollFeel.easeRatio)))
        easing -= out
        fraction += out
        // 尾巴不足 2 像素就一次走完，免得零星地一跳一跳。
        if abs(pending) < 2 {
            let last = Int(pending.rounded())
            self = GlideAxis()
            return last
        }
        let whole = fraction.rounded(.towardZero)
        fraction -= whole
        return Int(whole)
    }
}

/// 把一格格的滚轮变成连续滚动，并给出触控板式的手势阶段。时间单位毫秒。
public struct ScrollEngine {
    /// 停手多久算松开、转入惯性（与实测的 Mos 一致）。
    static let releaseAfter = 180.0

    private var x = GlideAxis(), y = GlideAxis()
    private var last = 0.0, lastInput = 0.0
    private enum State { case idle, touching, momentum }
    private var state = State.idle
    private var started = false
    public init() {}

    public var isIdle: Bool { state == .idle }

    public static func distance(_ pixels: Double, _ feel: ScrollFeel) -> Double {
        guard pixels != 0 else { return 0 }
        return (pixels < 0 ? -1 : 1) * max(abs(pixels), feel.step) * feel.gain
    }

    /// 一格滚轮。返回需要立刻补发的帧（惯性中再次拨动要先收掉惯性）。
    public mutating func input(x dx: Double, y dy: Double, at now: Double) -> [ScrollFrame] {
        var out: [ScrollFrame] = []
        if state == .momentum {
            if started { out.append(ScrollFrame(momentum: .ended)) }
            state = .idle
        }
        if state == .idle { state = .touching; started = false; last = now }
        x.push(dx); y.push(dy)
        lastInput = now
        return out
    }

    public mutating func frame(at now: Double, glide: Double) -> [ScrollFrame] {
        guard state != .idle else { return [] }
        let dt = min(max(now - last, 0), 50)
        last = now
        var f = ScrollFrame(x: x.advance(dt, glide: glide), y: y.advance(dt, glide: glide))
        let finished = x.pending == 0 && y.pending == 0
        let moved = f.x != 0 || f.y != 0

        if state == .touching {
            var out: [ScrollFrame] = []
            if moved {
                f.phase = started ? .changed : .began
                started = true
                out.append(f)
            }
            if now - lastInput >= Self.releaseAfter || (finished && now - lastInput >= Self.releaseAfter / 2) {
                if started { out.append(ScrollFrame(phase: .ended)) }
                started = false
                state = finished ? .idle : .momentum
            }
            return out
        }
        var out: [ScrollFrame] = []
        if moved {
            f.momentum = started ? .changed : .began
            started = true
            out.append(f)
        }
        if finished {
            if started { out.append(ScrollFrame(momentum: .ended)) }
            state = .idle
        }
        return out
    }

    public mutating func cancel() { self = ScrollEngine() }
}
