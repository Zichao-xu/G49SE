import InputKit
import SwiftUI
import UniformTypeIdentifiers

struct KeysPage: View {
    @ObservedObject var model: Model
    /// 四个物理键一直在列表里，打开就能改；带修饰键或键盘触发的排在后面。
    private static let fixed = [Trigger(.forward), Trigger(.back), Trigger(.middle), Trigger(.dpi)]
    private var extras: [Trigger] { model.bindings.map(\.trigger).filter { !Self.fixed.contains($0) } + model.drafts }

    var body: some View {
            Panel(title: "按键") { Text(model.lastPress.map { "刚才按了 " + $0 } ?? "按一下鼠标键，看有没有反应").lineLimit(1) } content: {
                ScrollView {
                    VStack(spacing: Space.xs) {
                        ForEach(Self.fixed, id: \.self) { row($0, removable: false) }
                        ForEach(extras, id: \.self) { row($0, removable: true) }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: .infinity)
                HStack {
                    let waiting = model.recording == "add"
                    Button(waiting ? "请按鼠标键或键盘键，可带 ⌃⌥⇧⌘…" : "＋ 增加一个按键") {
                        waiting ? model.cancelRecording() : model.record("add", model.addDraft)
                    }
                    .buttonStyle(PlateButton())
                    Spacer()
                    Text("左键和右键不在此列，免得点不了东西").font(Type.text(Type.note)).foregroundStyle(Ink.ink3)
                }
            }
            .frame(maxHeight: .infinity)
        .modifier(InputGate(model: model))
    }

    private func row(_ t: Trigger, removable: Bool) -> some View {
        let action = model.bindings.first { $0.trigger == t }?.action
        let slot = "action-\(t.name)"
        return HStack(spacing: Space.m) {
            Text(t.name).font(Type.text(Type.body, .medium)).foregroundStyle(Ink.ink).lineLimit(1).frame(width: 116, alignment: .leading)
            Rectangle().fill(Ink.rule).frame(height: 1)
            if !(removable && action == nil) {
                Text(model.inMouse(t) ? "存在鼠标里" : "靠软件").font(Type.text(Type.note)).foregroundStyle(Ink.ink3).fixedSize()
                    .help(model.inMouse(t) ? "换台电脑、关掉软件也有效" : "鼠标自己做不了这个动作，要 G49SE 在后台开着")
            }
            ActionMenu(model: model, label: model.recording == slot ? "请按快捷键…" : action?.name ?? HardwareCode.defaults[t.key]?.name ?? "选个动作", dim: action == nil, allowsClear: !removable, width: removable ? 148 : 176) { choice in
                switch choice {
                case .set(let a): model.bind(t, a)
                case .record: model.record(slot) { r in if case .keyboard(let k) = r.key { model.bind(t, .shortcut(key: k, mods: r.mods)) } else if case .button(let n) = r.key { model.bind(t, .mouse(n)) } }
                }
            }
            if removable { Button { model.removeRow(t) } label: { Image(systemName: "xmark").font(.system(size: Type.note, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Ink.ink3).accessibilityLabel("删除 \(t.name)") }
        }
        .padding(.leading, Space.m).padding(.trailing, Space.s).frame(height: 42)
        .plate(Chamfer(Cut.tile), fill: Ink.well, border: .clear)
    }
}

/// 动作选择：现成动作分组列出，另有录快捷键、打开应用或文件、运行脚本。
struct ActionMenu: View {
    enum Choice { case set(InputKit.Action?), record }
    @ObservedObject var model: Model
    var label: String, dim: Bool, allowsClear: Bool, width: CGFloat
    var pick: (Choice) -> Void

    var body: some View {
        Menu {
            if allowsClear { Button("恢复默认") { pick(.set(nil)) } }
            Button("停用这个键") { pick(.set(.nothing)) }
            Divider()
            Button("录一个快捷键…") { pick(.record) }
            Button("打开应用或文件…") { choose([]) { .open($0) } }
            Button("运行脚本…") { choose([.shellScript, .script, .unixExecutable]) { .script($0) } }
            Divider()
            ForEach(Library.groups) { g in
                Menu(g.title) { ForEach(g.items, id: \.0) { n, a in Button(n) { pick(.set(a)) } } }
            }
        } label: {
            HStack(spacing: Space.s) {
                Text(label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: Type.micro, weight: .bold)).foregroundStyle(Ink.ink3)
            }
            .foregroundStyle(dim ? Ink.ink3 : Ink.ink).frame(width: width, height: 28).contentShape(Rectangle())
            .accessibilityElement(children: .ignore).accessibilityLabel(label)
        }
        .menuStyle(.button).buttonStyle(PlateButton()).menuIndicator(.hidden).fixedSize()
    }

    private func choose(_ types: [UTType], _ make: @escaping (String) -> InputKit.Action) {
        let p = NSOpenPanel()
        p.canChooseDirectories = types.isEmpty; p.allowedContentTypes = types
        if types.isEmpty { p.directoryURL = URL(fileURLWithPath: "/Applications") }
        if p.runModal() == .OK, let u = p.url { pick(.set(make(u.path))) }
    }
}
