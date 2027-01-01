import MouseKit
import SwiftUI

struct PointerPage: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: Space.m) {
            DPIPanel(model: model)
            PollingPanel(model: model)
            TrackingPanel(model: model)
        }
        .disabled(model.link != .ready)
        .opacity(model.link == .ready ? 1 : 0.35)
        .overlay { if let g = gate { Gate(title: g.0, text: g.1, button: g.2, act: model.askHardwarePermission) } }
    }

    private var gate: (String, String, String?)? {
        switch model.link {
        case .ready: nil
        case .needsPermission: ("要先允许读写鼠标", "macOS 把这个接收器当成键盘，所以要开「输入监控」。\n在打开的列表里把 G49SE 的开关打开。\n这里只读鼠标的设置和按键，不看你打的字。", "去允许")
        case .searching: ("没找到鼠标", "插上 G49SE 的 2.4G 接收器，会自动连上。\n蓝牙模式改不了这些设置。", nil)
        case .asleep: ("鼠标睡着了", "动一下鼠标，会自动连上。", nil)
        case .wrongModel: ("这不是 G49SE", "接收器一样，但传感器型号不同。\n为免写坏，这里不改它的设置。滚轮和按键照常可用。", nil)
        }
    }
}

/// 某一页暂时不能用时的说明：原因 + 唯一的下一步。
struct Gate: View {
    var title: String, text: String, button: String?
    var act: () -> Void
    var body: some View {
        VStack(spacing: Space.m) {
            Text(title).font(Type.text(Type.title, .semibold)).foregroundStyle(Ink.ink)
            Text(text).font(Type.text(Type.body)).foregroundStyle(Ink.ink2).multilineTextAlignment(.center).lineSpacing(4)
            if let button { Button(button, action: act).buttonStyle(PlateButton(primary: true)).padding(.top, Space.xs) }
        }
        .padding(.horizontal, 36).padding(.vertical, 28)
        .plate(Chamfer(Cut.panel), fill: Color(white: 0.09), border: Color.white.opacity(0.16))
    }
}

// MARK: 灵敏度

struct DPIPanel: View {
    @ObservedObject var model: Model
    @State private var typing = false
    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    private var active: Int { model.hardware.active }
    private var value: Int { model.hardware.stages[active] }

    private func set(_ stage: Int, _ dpi: Int, done: Bool = true) { model.editHardware(done: done) { $0.stages[stage] = DPI.snap(dpi) } }
    private func nudge(_ n: Int) { set(active, value + n * DPI.step(at: n > 0 ? value : value - 1)) }

    var body: some View {
        Panel(title: "灵敏度", fills: true) { Text("第 \(active + 1) 档 / 共 5 档") } content: {
            HStack(alignment: .center, spacing: Space.l) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    ZStack(alignment: .trailing) {
                        if typing {
                            TextField("", text: $draft).textFieldStyle(.plain).multilineTextAlignment(.trailing).focused($focused)
                                .onSubmit(commit).onExitCommand { typing = false }
                                .onChange(of: focused) { _, on in if !on { commit() } }
                        } else {
                            Text(verbatim: "\(value)").contentTransition(still ? .identity : .numericText(value: Double(value)))
                                .onTapGesture { draft = "\(value)"; typing = true; DispatchQueue.main.async { focused = true } }
                                .help("点一下直接输入")
                        }
                    }
                    .font(Type.figure(Type.display, .regular)).foregroundStyle(Ink.ink)
                    .frame(width: 136, height: 58, alignment: .trailing)
                    Text("DPI").font(Type.mono(Type.note)).foregroundStyle(Ink.ink3)
                }
                Spacer()
                HStack(spacing: Space.s) {
                    Button { nudge(-1) } label: { Image(systemName: "minus").frame(width: 12) }.accessibilityLabel("调慢")
                    Button { nudge(1) } label: { Image(systemName: "plus").frame(width: 12) }.accessibilityLabel("调快")
                }
                .buttonStyle(PlateButton()).buttonRepeatBehavior(.enabled)
            }
            Spacer(minLength: 0)
            DPIRuler(model: model)
            Spacer(minLength: 0)
            HStack(spacing: Space.s) { ForEach(0..<5, id: \.self, content: cell) }
        }
        .animation(still ? nil : Motion.spring, value: model.hardware)
    }

    private func commit() {
        guard typing else { return }
        typing = false
        guard let n = Int(draft.trimmingCharacters(in: .whitespaces)) else { model.say("请输入 50 到 8000 之间的数字", bad: true); return }
        set(active, n)
        if DPI.snap(n) != n { model.say("鼠标只支持 50 到 8000、每 50 或 100 一级，已取最近的 \(DPI.snap(n))") }
    }

    private func cell(_ i: Int) -> some View {
        let on = i == active
        return Button { model.editHardware { $0.active = i } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(model.hardware.stages[i])").font(Type.figure(Type.title, on ? .semibold : .regular)).foregroundStyle(on ? Ink.ink : Ink.ink2)
                Text("\(i + 1) 档" + lamp(i)).font(Type.text(Type.note)).foregroundStyle(Ink.ink3)
            }
            .padding(.horizontal, Space.m).frame(maxWidth: .infinity, alignment: .leading).frame(height: 56)
            .plate(Chamfer(Cut.tile), fill: on ? Ink.accent : Ink.well, border: Color.white.opacity(on ? 0.3 : 0.05))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("第 \(i + 1) 档，\(model.hardware.stages[i]) DPI").accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 换档时鼠标灯闪的颜色，用字说，不往界面里加彩色。
    private func lamp(_ i: Int) -> String {
        guard i < model.lamps.count else { return "" }
        let c = model.lamps[i].map { $0 > 127 }
        let names: [[Bool]: String] = [[true, false, false]: "红灯", [false, true, false]: "绿灯", [false, false, true]: "蓝灯", [true, true, false]: "黄灯",
                                       [true, false, true]: "紫灯", [false, true, true]: "青灯", [true, true, true]: "白灯"]
        return names[c].map { " · " + $0 } ?? ""
    }
}

/// 对数刻度尺：每翻一倍走同样远，和手感一致。五个游标可直接拖。
struct DPIRuler: View {
    @ObservedObject var model: Model
    @State private var dragging: Int?
    @State private var grabbed = false
    private static let lo = log2(Double(DPI.range.lowerBound)), hi = log2(Double(DPI.range.upperBound))
    private static func ratio(_ d: Int) -> Double { (log2(Double(d)) - lo) / (hi - lo) }

    var body: some View {
        GeometryReader { g in
            let pad: CGFloat = 12, w = g.size.width - pad * 2
            let x = { (d: Int) in pad + w * Self.ratio(d) }
            ZStack(alignment: .topLeading) {
                Canvas { c, _ in
                    let now = model.hardware.stages[model.hardware.active]
                    c.fill(Path(CGRect(x: pad, y: 40, width: w, height: 1)), with: .color(Ink.ink4))
                    c.fill(Path(CGRect(x: pad, y: 39.5, width: x(now) - pad, height: 2)), with: .color(Ink.ink2))
                    var d = 50
                    while d <= 8000 {
                        let major = [50, 100, 200, 400, 800, 1600, 3200, 8000].contains(d)
                        c.fill(Path(CGRect(x: x(d), y: 40, width: 1, height: major ? 9 : 5)), with: .color(major ? Ink.ink3 : Ink.ink4))
                        if major { c.draw(Text(verbatim: "\(d)").font(Type.mono(Type.micro)).foregroundStyle(Ink.ink3), at: CGPoint(x: x(d), y: 57)) }
                        d += d < 400 ? 50 : d < 1600 ? 100 : d < 3200 ? 200 : 400
                    }
                }
                ForEach(0..<5, id: \.self) { i in
                    let on = i == model.hardware.active
                    VStack(spacing: 0) {
                        Text("\(i + 1)").font(Type.figure(Type.note, .semibold)).foregroundStyle(on ? Ink.onSignal : Ink.ink2)
                            .frame(width: 24, height: 18)
                            .plate(Slant(lean: 5), fill: on ? Ink.signal : Color(white: 0.17), border: Color.white.opacity(on ? 0 : 0.2))
                        Rectangle().fill(on ? Ink.signal : Ink.ink3).frame(width: 1, height: 20)
                    }
                    .position(x: x(model.hardware.stages[i]), y: 21)
                    .zIndex(on ? 1 : 0)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if dragging == nil {
                        let near = (0..<5).min { a, b in
                            let da = abs(x(model.hardware.stages[a]) - v.startLocation.x), db = abs(x(model.hardware.stages[b]) - v.startLocation.x)
                            return da == db ? a == model.hardware.active : da < db
                        }!
                        // 点在游标上是选它；点在空处就把当前游标移过来。
                        grabbed = abs(x(model.hardware.stages[near]) - v.startLocation.x) < 18
                        dragging = grabbed ? near : model.hardware.active
                        if grabbed { model.editHardware(done: false) { $0.active = near } }
                    }
                    guard let i = dragging, !grabbed || abs(v.translation.width) > 2 else { return }
                    let r = min(max((v.location.x - pad) / w, 0), 1)
                    model.editHardware(done: false) { $0.stages[i] = DPI.snap(Int(pow(2, Self.lo + r * (Self.hi - Self.lo)).rounded())) }
                }
                .onEnded { _ in if dragging != nil { dragging = nil; model.editHardware { _ in } } })
        }
        .frame(height: 64)
        .accessibilityHidden(true)
    }
}

// MARK: 回报率

struct PollingPanel: View {
    @ObservedObject var model: Model
    @Environment(\.accessibilityReduceMotion) private var still
    private var ratio: Double { min(Double(model.peakRate) / Double(model.hardware.polling.hertz), 1) }
    var body: some View {
        Panel(title: "回报率") { Text("越高越跟手，也越费电") } content: {
            SlantTabs(items: PollingRate.allCases.map { ($0, "\($0.hertz) Hz") }, selected: model.hardware.polling) { v in model.editHardware { $0.polling = v } }
            HStack(spacing: Space.l) {
                Text("实测").font(Type.text(Type.body, .medium)).foregroundStyle(Ink.ink2)
                HStack(spacing: 3) {
                    ForEach(0..<40, id: \.self) { i in
                        Slant(lean: 2).fill(ratio * 40 > Double(i) ? Ink.ink2 : Ink.ink4.opacity(0.5)).frame(height: 10)
                    }
                }
                .animation(still ? nil : Motion.spring, value: ratio)
                Text(model.peakRate > 0 ? "\(model.peakRate) 次 / 秒" : "快速晃一下").font(Type.figure(Type.body)).foregroundStyle(model.peakRate > 0 ? Ink.ink : Ink.ink3)
                    .frame(width: 92, alignment: .trailing)
            }
            .frame(height: 24)
            .help("鼠标移动时每秒实际报告的最多次数")
        }
    }
}

// MARK: 贴合桌面

struct TrackingPanel: View {
    @ObservedObject var model: Model
    var body: some View {
        Panel(title: "脚垫与抖动") { Text("垫高后指针乱晃，把这两项打开") } content: {
            HStack(spacing: Space.xxl) {
                SlantSwitch(title: "垫高模式", isOn: model.hardware.highLift) { v in model.editHardware { $0.highLift = v } }
                    .help("传感器离桌面 2 毫米内都能追踪；关掉是 1 毫米")
                SlantSwitch(title: "滤掉细碎抖动", isOn: model.hardware.steady) { v in model.editHardware { $0.steady = v } }
                    .help("官方驱动里叫「波纹控制」")
                Spacer(minLength: 0)
            }
        }
    }
}
