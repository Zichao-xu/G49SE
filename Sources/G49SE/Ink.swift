import AppKit
import SwiftUI

// 图纸语言，与 Xtrim 同一套：只有黑白灰；强调 = 白色弱玻璃；斜切角在右上和左下；
// 状态色只留给异常。全部尺寸、字号、动效只在这里定义。

enum Ink {
    static let ink = Color.white.opacity(0.92)
    static let ink2 = Color.white.opacity(0.64)
    static let ink3 = Color.white.opacity(0.42)
    static let ink4 = Color.white.opacity(0.22)
    static let rule = Color.white.opacity(0.10)
    static let panel = Color(red: 0.063, green: 0.067, blue: 0.078).opacity(0.72)
    static let well = Color.white.opacity(0.05)
    static let accent = Color.white.opacity(0.17)
    static let signal = Color.white
    static let warn = Color(red: 0.93, green: 0.68, blue: 0.28)
    static let onSignal = Color(white: 0.07)
}

enum Space { static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 20, xxl: CGFloat = 24 }
enum Cut { static let panel: CGFloat = 20, tile: CGFloat = 10, control: CGFloat = 7 }

enum Type {
    static let micro: CGFloat = 9, note: CGFloat = 11, body: CGFloat = 13, sub: CGFloat = 15, title: CGFloat = 17, large: CGFloat = 24, display: CGFloat = 52
    static func text(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s, weight: w) }
    static func mono(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s, weight: w, design: .monospaced) }
    static func figure(_ s: CGFloat, _ w: Font.Weight = .medium) -> Font { .system(size: s, weight: w).monospacedDigit() }
}

enum Motion {
    static let spring = Animation.spring(response: 0.32, dampingFraction: 0.78)
    static let press = Animation.spring(response: 0.18, dampingFraction: 0.7)
}

/// 斜切矩形，默认切右上与左下。
struct Chamfer: InsettableShape {
    var tr: CGFloat, bl: CGFloat, inset: CGFloat = 0
    init(_ c: CGFloat) { tr = c; bl = c }
    init(tr: CGFloat = 0, bl: CGFloat = 0) { self.tr = tr; self.bl = bl }
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        return Path { p in
            p.addLines([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX - tr, y: r.minY), CGPoint(x: r.maxX, y: r.minY + tr),
                        CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX + bl, y: r.maxY), CGPoint(x: r.minX, y: r.maxY - bl)])
            p.closeSubpath()
        }
    }
    func inset(by a: CGFloat) -> Chamfer { var s = self; s.inset += a; return s }
}

/// 平行四边形。
struct Slant: InsettableShape {
    var lean: CGFloat = 7, inset: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        return Path { p in
            p.addLines([CGPoint(x: r.minX + lean, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                        CGPoint(x: r.maxX - lean, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
            p.closeSubpath()
        }
    }
    func inset(by a: CGFloat) -> Slant { var s = self; s.inset += a; return s }
}

/// 角标：只画没有斜切的两个角。
struct Ticks: Shape {
    var length: CGFloat = 8
    func path(in r: CGRect) -> Path {
        Path { p in
            for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.maxY, -1, -1)] {
                p.move(to: CGPoint(x: x + dx * length, y: y)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + dy * length))
            }
        }
    }
}

extension View {
    func plate<S: InsettableShape>(_ shape: S, fill: Color = Ink.panel, border: Color = Color.white.opacity(0.07)) -> some View {
        background(shape.fill(fill)).overlay(shape.strokeBorder(border, lineWidth: 1).allowsHitTesting(false))
    }
}

/// 面板：标题行 + 内容。
struct Panel<Trailing: View, Content: View>: View {
    var title: String
    /// 撑满剩余高度，让右栏底边与图板对齐。
    var fills = false
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Slant(lean: 4).fill(Ink.signal).frame(width: 12, height: 8)
                Text(title).font(Type.text(Type.sub, .semibold)).foregroundStyle(Ink.ink)
                Spacer(minLength: Space.m)
                trailing().font(Type.text(Type.note)).foregroundStyle(Ink.ink3)
            }
            .frame(height: 20)
            content()
        }
        .padding(.horizontal, Space.xl).padding(.vertical, Space.l)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .plate(Chamfer(Cut.panel))
    }
}

/// 斜切分段选择：白玻璃块滑到选中项。
struct SlantTabs<Value: Hashable>: View {
    var items: [(Value, String)]
    var selected: Value?
    var height: CGFloat = 30
    var size: CGFloat = Type.body
    var onSelect: (Value) -> Void
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { v, label in
                Button { onSelect(v) } label: {
                    Text(label).font(Type.figure(size, selected == v ? .semibold : .regular))
                        .foregroundStyle(selected == v ? Ink.ink : Ink.ink2)
                        .frame(maxWidth: .infinity).frame(height: height)
                        .background {
                            if selected == v {
                                Slant().fill(Ink.accent).overlay(Slant().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                                    .matchedGeometryEffect(id: "on", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(selected == v ? .isSelected : [])
            }
        }
        .plate(Slant(), fill: Ink.well, border: .clear)
        .animation(still ? nil : Motion.spring, value: selected)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1).animation(Motion.press, value: configuration.isPressed)
    }
}

/// 能点的才长成按钮。主按钮全屏只允许一个。
struct PlateButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var on
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Type.text(Type.body, primary ? .semibold : .medium))
            .foregroundStyle(primary ? Ink.onSignal : Ink.ink)
            .padding(.horizontal, Space.m).frame(height: 28)
            .plate(Chamfer(Cut.control), fill: primary ? Ink.signal : Color.white.opacity(configuration.isPressed ? 0.16 : 0.09), border: Color.white.opacity(0.14))
            .opacity(on ? 1 : 0.35)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.96 : 1).animation(Motion.press, value: configuration.isPressed)
    }
}

struct SlantSwitch: View {
    var title: String
    var isOn: Bool
    var set: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button { set(!isOn) } label: {
            HStack(spacing: Space.s) {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Slant(lean: 5).fill(isOn ? Color.white.opacity(0.28) : Ink.well)
                        .overlay(Slant(lean: 5).strokeBorder(Color.white.opacity(isOn ? 0.34 : 0.16), lineWidth: 1))
                    Slant(lean: 4).fill(isOn ? Ink.signal : Ink.ink3).frame(width: 15, height: 10).padding(.horizontal, 4)
                }
                .frame(width: 36, height: 16)
                Text(title).font(Type.text(Type.body)).foregroundStyle(isOn ? Ink.ink : Ink.ink2).lineLimit(1).fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(still ? nil : Motion.spring, value: isOn)
        .accessibilityLabel(title).accessibilityValue(isOn ? "开" : "关")
    }
}

/// 刻度尺滑杆。拖动时连续变化，松手时才算一次完成的修改。
struct RulerSlider: View {
    var label: String
    var hint: String
    var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var text: String
    var change: (Double, Bool) -> Void
    @State private var hover = false
    private var ratio: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
    private func snap(_ v: Double) -> Double { min(max((v / step).rounded() * step, range.lowerBound), range.upperBound) }
    var body: some View {
        HStack(spacing: Space.l) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(Type.text(Type.body, .medium)).foregroundStyle(Ink.ink)
                Text(hint).font(Type.text(Type.note)).foregroundStyle(Ink.ink3)
            }
            .frame(width: 128, alignment: .leading)
            GeometryReader { g in
                let w = g.size.width - 12
                ZStack(alignment: .leading) {
                    Canvas { c, s in
                        for i in 0...40 {
                            let x = 6 + w * Double(i) / 40, h: CGFloat = i % 10 == 0 ? 10 : 5
                            c.fill(Path(CGRect(x: x, y: s.height / 2 - h / 2, width: 1, height: h)), with: .color(Double(i) / 40 <= ratio ? Ink.ink2 : Ink.ink4))
                        }
                    }
                    Slant(lean: 4).fill(Ink.signal.opacity(hover ? 1 : 0.86)).frame(width: 12, height: 18).offset(x: w * ratio)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { change(snap(range.lowerBound + (range.upperBound - range.lowerBound) * min(max(($0.location.x - 6) / w, 0), 1)), false) }
                    .onEnded { change(snap(range.lowerBound + (range.upperBound - range.lowerBound) * min(max(($0.location.x - 6) / w, 0), 1)), true) })
            }
            .frame(height: 24)
            Text(text).font(Type.figure(Type.body)).foregroundStyle(Ink.ink).frame(width: 66, alignment: .trailing)
        }
        .onHover { hover = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(text)
        .accessibilityAdjustableAction { change(snap(value + ($0 == .increment ? step : -step)), true) }
    }
}

// MARK: 窗口材质

/// 深色玻璃背景板。内容都坐在接近实底的面板上，壁纸再花也读得清。
struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.contentView = NSView(); g.cornerRadius = 0
            g.tintColor = NSColor(white: 0, alpha: 0.62)
            return g
        }
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}
