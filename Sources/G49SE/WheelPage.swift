import InputKit
import SwiftUI

struct WheelPage: View {
    @ObservedObject var model: Model
    private var s: ScrollPrefs { model.scroll }

    var body: some View {
        VStack(spacing: Space.m) {
            Panel(title: "手感") { AppMenu(model: model) } content: {
                GlideCurve(trail: model.trail, feel: s.feel, live: model.scrolling)
                RulerSlider(label: "步长", hint: "慢拨一格的起步距离", value: s.feel.step, range: ScrollFeel.stepRange, step: 1, text: "\(Int(s.feel.step)) 像素") { v, done in
                    model.editScroll(done: done) { $0.feel.step = v }
                }
                RulerSlider(label: "增益", hint: "滚得远近", value: s.feel.gain, range: ScrollFeel.gainRange, step: 0.1, text: String(format: "%.1f 倍", s.feel.gain)) { v, done in
                    model.editScroll(done: done) { $0.feel.gain = v }
                }
                RulerSlider(label: "滑行", hint: "停手后滑多久", value: s.feel.glide, range: ScrollFeel.glideRange, step: 10, text: "\(Int(s.feel.glide)) 毫秒") { v, done in
                    model.editScroll(done: done) { $0.feel.glide = v }
                }
            }
            Panel(title: "方向与功能键", fills: true) { EmptyView() } content: {
                HStack(alignment: .top, spacing: Space.xxl) {
                    VStack(alignment: .leading, spacing: Space.m) {
                        SlantSwitch(title: "竖向平滑", isOn: s.smoothVertical) { v in model.editScroll { $0.smoothVertical = v } }
                        SlantSwitch(title: "横向平滑", isOn: s.smoothHorizontal) { v in model.editScroll { $0.smoothHorizontal = v } }
                        SlantSwitch(title: "像触控板一样", isOn: s.trackpad) { v in model.editScroll { $0.trackpad = v } }
                            .help("能到顶回弹、横滚返回上一页")
                    }
                    VStack(alignment: .leading, spacing: Space.m) {
                        SlantSwitch(title: "竖向反转", isOn: s.reverseVertical) { v in model.editScroll { $0.reverseVertical = v } }
                        SlantSwitch(title: "横向反转", isOn: s.reverseHorizontal) { v in model.editScroll { $0.reverseHorizontal = v } }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: Space.s) {
                        HoldKey(model: model, title: "按住加速", slot: "boost", key: s.boost) { k in model.editScroll { $0.boost = k } }
                        HoldKey(model: model, title: "按住竖变横", slot: "sideways", key: s.sideways) { k in model.editScroll { $0.sideways = k } }
                        HoldKey(model: model, title: "按住不平滑", slot: "precise", key: s.precise) { k in model.editScroll { $0.precise = k } }
                    }
                }
            }
        }
        .modifier(InputGate(model: model))
    }
}

/// 滚轮与按键两页共用的门：没权限或 Mos 还在跑时说明原因。
struct InputGate: ViewModifier {
    @ObservedObject var model: Model
    func body(content: Content) -> some View {
        let blocked = !model.inputRunning
        content.disabled(blocked).opacity(blocked ? 0.4 : 1).overlay {
            // 先拿权限再换掉 Mos，中间滚轮不会有一段变生硬。
            if !model.inputPermitted {
                Gate(title: "要先允许接管滚轮", text: "平滑滚动和按键绑定需要「辅助功能」权限。\n在打开的列表里把 G49SE 的开关打开，这里会自动生效。\n列表里没有它，就点下面的 + 从「应用程序」里选。", button: "去允许", act: model.askInputPermission)
            } else if model.mosRunning {
                Gate(title: "Mos 还在运行", text: "两个程序同时改滚轮会打架，所以这边先让位。\n手感已照你的 Mos 调好，可以直接换过来。", button: "退出 Mos，换成这个", act: model.replaceMos)
            } else if blocked {
                Gate(title: "系统没让接管滚轮", text: "在「辅助功能」里把 G49SE 关掉再打开一次。", button: "去设置", act: model.askInputPermission)
            }
        }
    }
}

/// 给某个应用单独调手感。平时只是标题旁一行淡字；正在单独调某个应用时写明是谁。
struct AppMenu: View {
    @ObservedObject var model: Model

    var body: some View {
        Menu {
            if let r = model.rule {
                Button("回到通用手感") { model.scope = nil }
                Button("删除「\(r.name)」的单独设置") { model.removeApp(r.bundleID) }
                Divider()
            }
            if !model.prefs.apps.isEmpty {
                Section("已单独设置") { ForEach(model.prefs.apps) { a in Button(a.name) { model.scope = a.bundleID } } }
            }
            Section("给正在运行的应用单独设") {
                ForEach(running, id: \.self) { u in Button(FileManager.default.displayName(atPath: u.path)) { model.addApp(u) } }
            }
            Button("从访达选择…", action: choose)
        } label: {
            HStack(spacing: Space.xs) {
                Text(model.rule.map { "只对 \($0.name)" } ?? "为某个应用单独设").lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: Type.micro, weight: .bold))
            }
            .font(Type.text(Type.note, model.rule == nil ? .regular : .semibold))
            .foregroundStyle(model.rule == nil ? Ink.ink3 : Ink.ink)
            .frame(height: 20).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private var running: [URL] {
        let have = Set(model.prefs.apps.map(\.bundleID))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !have.contains($0.bundleIdentifier ?? "") && $0.processIdentifier != getpid() }
            .compactMap(\.bundleURL).sorted { $0.lastPathComponent.localizedCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications"); p.allowedContentTypes = [.application]
        if p.runModal() == .OK, let u = p.url { model.addApp(u) }
    }
}

/// 「按住某键时……」的选键器。
struct HoldKey: View {
    @ObservedObject var model: Model
    var title: String, slot: String
    var key: Key?
    var set: (Key?) -> Void
    var body: some View {
        let waiting = model.recording == slot
        HStack(spacing: Space.s) {
            Text(title).font(Type.text(Type.body)).foregroundStyle(Ink.ink2).fixedSize()
            Menu {
                Button("不用") { set(nil) }
                Divider()
                ForEach([("⌃ Control", Mods.control), ("⌥ Option", .option), ("⇧ Shift", .shift), ("⌘ Command", .command)], id: \.0) { n, m in Button(n) { set(.modifier(m)) } }
                Divider()
                Button("按一个键来录…") { model.record(slot) { set($0.key) } }
            } label: { Text(waiting ? "请按键…" : key?.name ?? "不用").font(Type.text(Type.body)).foregroundStyle(key == nil && !waiting ? Ink.ink3 : Ink.ink).lineLimit(1).frame(width: 74) }
                .menuStyle(.button).buttonStyle(PlateButton()).menuIndicator(.hidden).fixedSize()
        }
    }
}

/// 滚轮曲线。平时画「拨一格」的预计轨迹；真在滚时换成实况：细线是一格格的输入，点是平滑后的速度。
struct GlideCurve: View {
    var trail: GlideTrail
    var feel: ScrollFeel
    var live: Bool
    private static let span = 1500.0

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !live)) { _ in
            Canvas { c, s in
                let now = GlideTrail.now(), live = trail.snapshot(since: now - Self.span)
                let base = s.height - 18
                c.fill(Path(CGRect(x: 0, y: base, width: s.width, height: 1)), with: .color(Ink.ink4))
                for i in 0...15 { c.fill(Path(CGRect(x: (s.width - 1) * Double(i) / 15, y: base, width: 1, height: i % 5 == 0 ? 6 : 3)), with: .color(i % 5 == 0 ? Ink.ink3 : Ink.ink4)) }
                if live.frames.isEmpty { preview(c, s, base) } else { draw(live, now, c, s, base) }
            }
        }
        .frame(height: 132)
        .accessibilityHidden(true)
    }

    private func label(_ c: GraphicsContext, _ t: String, _ p: CGPoint, _ a: UnitPoint) {
        c.draw(Text(verbatim: t).font(Type.mono(Type.micro)).foregroundStyle(Ink.ink3), at: p, anchor: a)
    }

    private func preview(_ c: GraphicsContext, _ s: CGSize, _ base: CGFloat) {
        var e = ScrollEngine(), y = 0.0, t = 0.0
        let total = ScrollEngine.distance(1, feel)
        _ = e.input(x: 0, y: total, at: 0)
        while t <= Self.span {
            y += e.frame(at: t, glide: feel.glide).reduce(0) { $0 + Double($1.y) }
            let p = CGPoint(x: s.width * t / Self.span, y: base - (base - 16) * y / max(total, 1))
            c.fill(Path(ellipseIn: CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2)), with: .color(Ink.ink2))
            t += 1000 / 120
        }
        label(c, "拨一格 · \(Int(total.rounded())) 像素", CGPoint(x: s.width, y: 2), .topTrailing)
        label(c, "0", CGPoint(x: 0, y: s.height), .bottomLeading)
        label(c, "1.5 秒", CGPoint(x: s.width, y: s.height), .bottomTrailing)
    }

    private func draw(_ live: (ticks: [(Double, Double)], frames: [(Double, Double)]), _ now: Double, _ c: GraphicsContext, _ s: CGSize, _ base: CGFloat) {
        // 前后 5 帧取平均：慢滚时每帧只有 1～3 像素，直接画会成几条横线。
        let speed = live.frames.indices.map { i -> Double in
            let near = live.frames[max(0, i - 2)...min(live.frames.count - 1, i + 2)].filter { abs($0.0 - live.frames[i].0) < 40 }
            return near.reduce(0) { $0 + abs($1.1) } / Double(near.count)
        }
        let peak = max(speed.max() ?? 1, 6)
        let x = { (t: Double) in s.width * (1 - (now - t) / Self.span) }
        for (t, _) in live.ticks { c.fill(Path(CGRect(x: x(t), y: 14, width: 1, height: base - 14)), with: .color(Ink.ink4)) }
        for (i, f) in live.frames.enumerated() {
            let p = CGPoint(x: x(f.0), y: base - (base - 18) * speed[i] / peak), r: CGFloat = i == live.frames.count - 1 ? 2.5 : 1.2
            c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(i == live.frames.count - 1 ? Ink.signal : Ink.ink2))
        }
        label(c, "共 \(Int(abs(live.frames.reduce(0) { $0 + $1.1 }))) 像素", CGPoint(x: s.width, y: 2), .topTrailing)
        label(c, "1.5 秒前", CGPoint(x: 0, y: s.height), .bottomLeading)
        label(c, "现在", CGPoint(x: s.width, y: s.height), .bottomTrailing)
    }
}
