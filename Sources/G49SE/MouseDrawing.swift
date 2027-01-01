import InputKit
import SwiftUI

/// G49SE 俯视图。坐标单位毫米，按公开尺寸 120.8 × 64.3 绘制，原点在前缘中点。
enum Blueprint {
    static let length: CGFloat = 120.8, width: CGFloat = 64.3

    static let outline: CGPath = {
        let p = CGMutablePath()
        func half(_ s: CGFloat) {
            p.move(to: CGPoint(x: 0, y: 0))
            p.addCurve(to: CGPoint(x: s * 25.5, y: 2.6), control1: CGPoint(x: s * 9, y: -0.4), control2: CGPoint(x: s * 20, y: 0.2))
            p.addCurve(to: CGPoint(x: s * 29.6, y: 16), control1: CGPoint(x: s * 28.8, y: 4.4), control2: CGPoint(x: s * 29.8, y: 9))
            p.addCurve(to: CGPoint(x: s * 28.3, y: 54), control1: CGPoint(x: s * 29.2, y: 30), control2: CGPoint(x: s * 27.6, y: 42))
            p.addCurve(to: CGPoint(x: s * 32.15, y: 86), control1: CGPoint(x: s * 29, y: 66), control2: CGPoint(x: s * 32.15, y: 74))
            p.addCurve(to: CGPoint(x: 0, y: 120.8), control1: CGPoint(x: s * 32.15, y: 107), control2: CGPoint(x: s * 19, y: 120.8))
            p.addLine(to: CGPoint(x: 0, y: 0)); p.closeSubpath()
        }
        half(1); half(-1)
        return p.union(CGMutablePath())
    }()

    private static func polygon(_ pts: [(CGFloat, CGFloat)]) -> CGPath {
        let p = CGMutablePath(); p.addLines(between: pts.map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath(); return p
    }
    private static func main(_ s: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: s * 0.6, y: -4)); p.addLine(to: CGPoint(x: s * 0.6, y: 9)); p.addLine(to: CGPoint(x: s * 5.4, y: 13)); p.addLine(to: CGPoint(x: s * 5.4, y: 53))
        p.addCurve(to: CGPoint(x: s * 40, y: 35), control1: CGPoint(x: s * 16, y: 51), control2: CGPoint(x: s * 24, y: 44))
        p.addLine(to: CGPoint(x: s * 40, y: -4)); p.closeSubpath()
        return p.intersection(outline)
    }
    private static func side(_ a: CGFloat, _ b: CGFloat) -> CGPath { polygon([(-40, a), (-25.2, a + 1.5), (-25.2, b), (-40, b - 1.5)]).intersection(outline) }

    static let left = main(-1), right = main(1)
    static let wheel = CGPath(roundedRect: CGRect(x: -3.2, y: 15, width: 6.4, height: 19), cornerWidth: 2, cornerHeight: 2, transform: nil)
    static let dpi = polygon([(-2.6, 40), (1.4, 40), (2.6, 41.2), (2.6, 48), (-1.4, 48), (-2.6, 46.8)])
    static let forward = side(43, 57.5), back = side(59.5, 75)
}

struct Part: Shape {
    var path: CGPath
    func path(in r: CGRect) -> Path {
        let k = r.height / Blueprint.length
        return Path(path).applying(CGAffineTransform(translationX: r.midX, y: r.minY).scaledBy(x: k, y: k))
    }
}

/// 左侧图板：鼠标线稿 + 引线。按下哪个键，图上哪一块就填成实心白。
struct MouseBoard: View {
    @ObservedObject var model: Model
    @Environment(\.accessibilityReduceMotion) private var still
    private let scale: CGFloat = 3.2

    private func part(_ p: CGPath, _ bit: UInt8, idle: Double = 0) -> some View {
        let on = model.pressed & bit != 0
        return Part(path: p).fill(Color.white.opacity(on ? 0.92 : idle))
            .overlay(Part(path: p).stroke(Color.white.opacity(0.42), lineWidth: 1))
            .animation(still ? nil : Motion.press, value: on)
    }

    private func action(_ k: Key) -> String { (model.prefs.bindings.first { $0.trigger == Trigger(k) }?.action ?? HardwareCode.defaults[k]!).name }

    var body: some View {
        GeometryReader { g in
            let h = Blueprint.length * scale, w = Blueprint.width * scale
            let cx = g.size.width / 2 + 30, top = (g.size.height - h - 20) / 2
            ZStack(alignment: .topLeading) {
                grid
                Ticks(length: 10).stroke(Ink.ink4, lineWidth: 1).padding(Space.m)
                ZStack {
                    Part(path: Blueprint.outline).fill(Color(white: 0.075))
                    contours
                    Part(path: Blueprint.outline).stroke(Color.white.opacity(0.7), lineWidth: 1.25)
                    part(Blueprint.left, 1); part(Blueprint.right, 2)
                    part(Blueprint.wheel, 4, idle: 0.14)
                    part(Blueprint.dpi, 0x20, idle: 0.07)
                    part(Blueprint.forward, 0x10, idle: 0.14); part(Blueprint.back, 0x08, idle: 0.14)
                }
                .frame(width: w, height: h).position(x: cx, y: top + h / 2)
                .opacity(model.link == .ready ? 1 : 0.45)

                dimensions(cx: cx, top: top, w: w, h: h)
                callout("前进键", action(.forward), from: CGPoint(x: cx - 27.5 * scale, y: top + 50 * scale), y: top + 36 * scale)
                callout("后退键", action(.back), from: CGPoint(x: cx - 27.5 * scale, y: top + 67 * scale), y: top + 67 * scale)
                callout("滚轮", action(.middle), from: CGPoint(x: cx - 1, y: top + 21 * scale), y: top + 8 * scale)
                callout("DPI 键", action(.dpi), from: CGPoint(x: cx - 1, y: top + 45 * scale), y: top + 96 * scale, elbow: cx - 9 * scale)
            }
        }
        .plate(Chamfer(Cut.panel))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("鼠标示意图，按下的键会亮起")
    }

    private var grid: some View {
        Canvas { c, s in
            for x in stride(from: 24.0, to: s.width - 12, by: 24) { for y in stride(from: 24.0, to: s.height - 12, by: 24) {
                c.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(.white.opacity(0.13)))
            } }
        }
    }

    /// 掌托处的等高线。
    private var contours: some View {
        ForEach(1..<5) { i in
            let k = 1 - CGFloat(i) * 0.19
            Part(path: Blueprint.outline.copy(using: [CGAffineTransform(translationX: 0, y: 84 * (1 - k)).scaledBy(x: k, y: k)])!)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
                .mask(alignment: .bottom) { LinearGradient(colors: [.clear, .white], startPoint: UnitPoint(x: 0, y: 0.45), endPoint: UnitPoint(x: 0, y: 0.7)) }
        }
    }

    private func dimensions(cx: CGFloat, top: CGFloat, w: CGFloat, h: CGFloat) -> some View {
        let x = cx + w / 2 + 18, y = top + h + 20
        return ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: x, y: top)); p.addLine(to: CGPoint(x: x, y: top + h))
                p.move(to: CGPoint(x: x - 4, y: top)); p.addLine(to: CGPoint(x: x + 4, y: top))
                p.move(to: CGPoint(x: x - 4, y: top + h)); p.addLine(to: CGPoint(x: x + 4, y: top + h))
                p.move(to: CGPoint(x: cx - w / 2, y: y)); p.addLine(to: CGPoint(x: cx + w / 2, y: y))
                p.move(to: CGPoint(x: cx - w / 2, y: y - 4)); p.addLine(to: CGPoint(x: cx - w / 2, y: y + 4))
                p.move(to: CGPoint(x: cx + w / 2, y: y - 4)); p.addLine(to: CGPoint(x: cx + w / 2, y: y + 4))
            }
            .stroke(Ink.ink4, lineWidth: 1)
            Text("120.8").font(Type.mono(Type.micro)).foregroundStyle(Ink.ink3).fixedSize().rotationEffect(.degrees(90)).position(x: x + 11, y: top + h / 2)
            Text("64.3 mm").font(Type.mono(Type.micro)).foregroundStyle(Ink.ink3).fixedSize().position(x: cx, y: y + 11)
        }
    }

    private func callout(_ name: String, _ action: String, from: CGPoint, y: CGFloat, elbow: CGFloat = Space.xl + 70) -> some View {
        let x = Space.xl
        return ZStack(alignment: .topLeading) {
            Path { p in p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: elbow, y: y)); p.addLine(to: from) }.stroke(Ink.ink3, lineWidth: 1)
            Rectangle().fill(Ink.signal).frame(width: 3, height: 3).position(from)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(Type.text(Type.body, .medium)).foregroundStyle(Ink.ink)
                    .frame(height: 16)
                Text(action).font(Type.text(Type.note)).foregroundStyle(Ink.ink3).lineLimit(1).padding(.top, 5)
            }
            .frame(width: 78, alignment: .leading)
            .offset(x: x, y: y - 20)
        }
    }
}
