import AppKit
import InputKit
import SwiftUI

struct RootView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: Space.m) {
            header
            HStack(alignment: .top, spacing: Space.m) {
                MouseBoard(model: model).frame(width: 372)
                Group {
                    switch model.page {
                    case .pointer: PointerPage(model: model)
                    case .wheel: WheelPage(model: model)
                    case .keys: KeysPage(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            footer
        }
        .padding(.horizontal, Space.xxl).padding(.bottom, Space.l).padding(.top, 38)
        .frame(width: RootView.size.width, height: RootView.size.height)
        .background(Backdrop())
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .focusEffectDisabled()
    }

    static let size = CGSize(width: 1000, height: 676)

    private var header: some View {
        HStack(alignment: .center, spacing: Space.l) {
            Text("G49SE").font(Type.text(Type.large, .heavy)).tracking(0.5).foregroundStyle(Ink.ink)
            Text(status).font(Type.text(Type.body)).foregroundStyle(Ink.ink3)
            Spacer()
            BatteryGauge(level: model.link == .ready ? model.battery : nil)
        }
        .frame(height: 36)
        // 标签钉在正中，不随两边文字长短移动。
        .overlay { SlantTabs(items: Model.Page.allCases.map { ($0, $0.rawValue) }, selected: model.page, height: 32) { p in model.cancelRecording(); model.page = p }.frame(width: 300) }
    }

    private var status: String {
        switch model.link {
        case .ready: "2.4G 已连接"
        case .asleep: "鼠标睡着了"
        case .needsPermission: "等待允许"
        case .searching: "没找到鼠标"
        case .wrongModel: "型号不同"
        }
    }

    private var storage: String {
        switch model.page {
        case .pointer: "这一页都存在鼠标里，换台电脑也有效"
        case .wheel: "这一页靠软件，关掉窗口会继续在后台工作"
        case .keys: "能存的都存进鼠标；存不了的靠软件在后台做"
        }
    }

    private var footer: some View {
        HStack(spacing: Space.l) {
            SlantSwitch(title: "开机启动", isOn: model.startsAtLogin, set: model.setLogin)
            Text(storage).font(Type.text(Type.note)).foregroundStyle(Ink.ink3)
            Spacer()
            Text(model.note.text).font(Type.text(Type.note)).foregroundStyle(model.note.bad ? Ink.warn : Ink.ink2).lineLimit(1)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: model.note)
            Button("撤销", action: model.undo).disabled(!model.canUndo)
            Button("鼠标恢复最初", action: model.restoreOriginal).disabled(!model.differsFromOriginal || model.saving).help("把灵敏度和回报率恢复到第一次连接时的样子")
        }
        .buttonStyle(PlateButton())
        .frame(height: 30)
    }
}

/// 电量：十格斜条 + 数字。宽度固定，没读到时显示短横。
struct BatteryGauge: View {
    var level: Int?
    var body: some View {
        HStack(spacing: Space.s) {
            HStack(spacing: 2) {
                ForEach(0..<10, id: \.self) { i in
                    Slant(lean: 2).fill((level ?? 0) > i * 10 ? (level! <= 15 ? Ink.warn : Ink.ink2) : Ink.ink4.opacity(0.6)).frame(width: 7, height: 10)
                }
            }
            Text(level.map { "\($0)%" } ?? "—").font(Type.figure(Type.body)).foregroundStyle(Ink.ink).frame(width: 40, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("电量").accessibilityValue(level.map { "百分之 \($0)" } ?? "未知")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var model: Model!

    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        var demo: String?
        #if DEBUG
        if let i = args.firstIndex(of: "--demo") { demo = args[i + 1] }
        #endif
        model = Model(demo: demo)
        if let i = args.firstIndex(of: "--page"), let p = Model.Page(rawValue: args[i + 1]) { model.page = p }
        NSApp.mainMenu = menu()
        // 开机自启时安静待在后台；自己点开才出窗口。
        #if DEBUG
        if let i = args.firstIndex(of: "--shot") { shoot(to: args[i + 1]); return }
        #endif
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin { show() }
    }

    #if DEBUG
    /// 走查用：在屏幕外渲染一张 2 倍图后退出。玻璃背景用纯黑代替。
    private func shoot(to path: String) {
        let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -4000, y: -4000), size: RootView.size), styleMask: .borderless, backing: .buffered, defer: false)
        let v = NSHostingView(rootView: RootView(model: model).background(Color(white: 0.05)))
        w.appearance = NSAppearance(named: .darkAqua); w.contentView = v; w.orderFrontRegardless()
        model.windowShown(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
            exit(0)
        }
    }
    #endif

    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return true }

    private func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: RootView.size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "G49SE"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
            w.isOpaque = false; w.backgroundColor = .clear; w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false; w.isMovableByWindowBackground = false
            w.contentView = NSHostingView(rootView: RootView(model: model)); w.setContentSize(RootView.size)
            w.delegate = self; w.center(); w.setFrameAutosaveName("main")
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if NSApp.isActive { model.windowShown(true) }
    }

    func windowWillClose(_ n: Notification) { model.windowShown(false); NSApp.setActivationPolicy(.accessory) }
    // 只有真正在用这个窗口时才逐条读鼠标报告。台前调度里退到侧边的窗口也算「可见」，所以按前后台判断。
    func applicationDidBecomeActive(_ n: Notification) { if window?.isVisible == true { model.windowShown(true) } }
    func applicationDidResignActive(_ n: Notification) { model.windowShown(false) }

    @objc private func undo() { model.undo() }

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) { let i = NSMenuItem(), m = NSMenu(title: title); m.items = items; i.submenu = m; bar.addItem(i) }
        let u = NSMenuItem(title: "撤销", action: #selector(undo), keyEquivalent: "z"); u.target = self
        add("G49SE", [NSMenuItem(title: "隐藏 G49SE", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"), .separator(),
                      NSMenuItem(title: "退出（滚轮恢复系统原样）", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")])
        add("编辑", [u])
        add("窗口", [NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
                   NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")])
        return bar
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
