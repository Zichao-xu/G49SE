import AppKit
import Carbon.HIToolbox
import InputKit
import MouseKit
import ServiceManagement
import SwiftUI

/// 滚动画面用的短时缓冲，不触发界面刷新；由画布按帧来取。
final class GlideTrail {
    private let lock = NSLock()
    private var ticks: [(Double, Double)] = [], frames: [(Double, Double)] = []
    func add(_ t: Trace) {
        lock.lock(); defer { lock.unlock() }
        switch t {
        case .tick(let a, let p): ticks.append((a, p)); if ticks.count > 200 { ticks.removeFirst(100) }
        case .glide(let a, let p): frames.append((a, p)); if frames.count > 1200 { frames.removeFirst(600) }
        case .press: break
        }
    }
    func snapshot(since: Double) -> (ticks: [(Double, Double)], frames: [(Double, Double)]) {
        lock.lock(); defer { lock.unlock() }
        return (ticks.filter { $0.0 >= since }, frames.filter { $0.0 >= since })
    }
    static func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6 }
}

@MainActor
final class Model: ObservableObject {
    enum Link: Equatable { case needsPermission, searching, asleep, wrongModel, ready }
    enum Page: String, CaseIterable { case pointer = "指针", wheel = "滚轮", keys = "按键" }
    struct Note: Equatable { var text: String; var bad = false }

    @Published var page = Page.pointer
    @Published var note = Note(text: "")

    // 鼠标硬件
    @Published private(set) var link = Link.searching
    @Published private(set) var hardware = PointerSettings(stages: [400, 800, 1600, 2400, 4000], active: 2, polling: .hz1000)
    @Published private(set) var lamps: [[UInt8]] = []
    @Published private(set) var battery: Int?
    @Published private(set) var pressed: UInt8 = 0
    @Published private(set) var peakRate = 0
    @Published private(set) var saving = false

    // 滚轮与按键
    @Published private(set) var prefs: Prefs
    @Published private(set) var inputPermitted = InputTap.permitted
    @Published private(set) var inputRunning = false
    @Published private(set) var mosRunning = false
    /// 正在调哪个应用的滚轮；nil = 通用。
    @Published var scope: String?
    @Published var recording: String?
    /// 刚录到、还没选动作的按键。选好动作前它照常工作。
    @Published private(set) var drafts: [Trigger] = []
    @Published private(set) var lastPress: String?
    /// 最近滚过。曲线只在这时逐帧重画，闲着不耗电。
    @Published private(set) var scrolling = false
    @Published private(set) var startsAtLogin = SMAppService.mainApp.status == .enabled

    let trail = GlideTrail()
    private let input = InputTap()
    private let store: PrefsStore
    private var service: MouseService!
    private var memory: Memory?
    private var saveTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var keyTask: Task<Void, Never>?
    private var recordTimeout: Task<Void, Never>?
    private var scrollTask: Task<Void, Never>?
    private var open = false, attached = false
    /// 鼠标键位图，与由鼠标里存的动作推回来的位图，合起来就是图上亮的键。
    private var direct: UInt8 = 0, keyed: UInt8 = 0

    /// 撤销记录：鼠标内存或软件设置，按发生顺序。
    private enum Past { case hardware(Memory), prefs(Prefs) }
    @Published private var history: [Past] = []
    var canUndo: Bool { !history.isEmpty && !saving }
    private var editing: Prefs?

    private static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("G49SE")
    private let originalURL: URL
    private static let writtenKey = "keysInMouse"

    init(demo: String? = nil) {
        let dir = demo == nil ? Self.support : FileManager.default.temporaryDirectory.appendingPathComponent("G49SE-demo-\(getpid())")
        store = PrefsStore(url: dir.appendingPathComponent("settings.json"))
        originalURL = dir.appendingPathComponent("mouse-original.json")
        prefs = store.load()
        #if DEBUG
        if let demo { service = DemoService(state: demo) { [weak self] e in DispatchQueue.main.async { self?.handle(e) } } }
        #endif
        if service == nil { service = HIDService { [weak self] e in DispatchQueue.main.async { self?.handle(e) } } }
        Performer.onFailure = { [weak self] t in DispatchQueue.main.async { self?.say(t, bad: true) } }
        input.update(prefs)
        let center = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.syncInput() } }
        }
        syncInput()
        watchPermission()
        if demo == nil { syncKeysInBackground() }
        #if DEBUG
        if demo != nil { inputPermitted = demo != "locked"; inputRunning = inputPermitted; mosRunning = demo == "mos"; inputRunning = inputRunning && !mosRunning }
        if demo == "rich" {
            prefs.apps = [AppRule(bundleID: "a", name: "Figma", scroll: .init()), AppRule(bundleID: "b", name: "Visual Studio Code", scroll: .init())]
            prefs.bindings = [.init(trigger: Trigger(.button(4)), action: .system(.missionControl)), .init(trigger: Trigger(.button(3), .control), action: .shortcut(key: 21, mods: [.command, .shift, .control])),
                              .init(trigger: Trigger(.button(2), [.command, .option]), action: .open("/System/Applications/Calculator.app"))]
            lastPress = "前进键 → 调度中心"; scope = "b"
            for i in 0..<60 { trail.add(.glide(time: GlideTrail.now() + 900 - Double(60 - i) * 16, pixels: 30 * exp(-Double(i % 30) / 9))); if i % 30 == 0 { trail.add(.tick(time: GlideTrail.now() + 900 - Double(60 - i) * 16, pixels: 1)) } }
            peakRate = 818
        }
        #endif
    }

    // MARK: 滚轮与按键

    private static let mosID = "com.caldis.Mos"

    /// 两个程序同时改滚轮会互相打架，所以 Mos 在跑时这边让位。
    private func syncInput() {
        #if DEBUG
        if service is DemoService { return }
        #endif
        mosRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.mosID).isEmpty
        inputPermitted = InputTap.permitted
        if mosRunning || !inputPermitted { input.stop() } else { input.start() }
        inputRunning = input.running
    }

    /// 权限可能随时被给出或收回；没拿到时每秒看一次，拿到后放慢。
    private func watchPermission() {
        Task { [weak self] in
            while let self {
                try? await Task.sleep(nanoseconds: self.inputRunning ? 3_000_000_000 : 1_000_000_000)
                if InputTap.permitted != self.inputPermitted { self.syncInput() }
                if self.open, self.link == .needsPermission, self.service.isPermitted { self.link = .searching; self.service.start() }
            }
        }
    }

    /// 系统的授权框只出现一次，之后再请求毫无反应，所以每次都同时打开对应的设置页。
    func askInputPermission() { InputTap.requestPermission(); openSettings("Privacy_Accessibility") }
    func askHardwarePermission() { HIDService.requestPermission(); openSettings("Privacy_ListenEvent") }
    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    func replaceMos() {
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: Self.mosID)
        all.forEach { $0.terminate() }
        say("正在退出 Mos…")
        Task {
            for _ in 0..<20 where all.contains(where: { !$0.isTerminated }) { try? await Task.sleep(nanoseconds: 150_000_000) }
            syncInput()
            if mosRunning { say("Mos 没有退出。请在「活动监视器」里手动退出它", bad: true) }
            else if inputRunning { say("Mos 已退出，滚轮由这里接手") }
            else { say("Mos 已退出，但这里没能接管滚轮。在「辅助功能」里把 G49SE 关掉再打开一次", bad: true) }
        }
    }

    /// 改软件设置。连续拖动算一次：`done` 为真时才记入撤销并存盘。
    func edit(done: Bool = true, _ change: (inout Prefs) -> Void) {
        if editing == nil { editing = prefs }
        change(&prefs)
        input.update(prefs)
        guard done, let before = editing else { return }
        editing = nil
        guard before != prefs else { return }
        history.append(.prefs(before)); if history.count > 50 { history.removeFirst() }
        persist()
    }

    private func persist(_ done: String = "已生效") {
        do { try store.save(prefs); say(done); syncKeys() } catch { say("设置没存上：\(error.localizedDescription)", bad: true) }
    }

    var rule: AppRule? { prefs.apps.first { $0.bundleID == scope } }
    var scroll: ScrollPrefs { prefs.scroll(for: scope) }
    var bindings: [InputKit.Binding] { prefs.bindings }

    func editScroll(done: Bool = true, _ change: (inout ScrollPrefs) -> Void) {
        edit(done: done) { p in
            guard let scope else { change(&p.scroll); return }
            guard let i = p.apps.firstIndex(where: { $0.bundleID == scope }) else { return }
            change(&p.apps[i].scroll)
        }
    }

    func bind(_ t: Trigger, _ a: InputKit.Action?) {
        edit { p in
            let i = p.bindings.firstIndex { $0.trigger == t }
            if a != nil { drafts.removeAll { $0 == t } }
            switch (i, a) {
            case (let i?, let a?): p.bindings[i].action = a
            case (let i?, nil): p.bindings.remove(at: i)
            case (nil, let a?): p.bindings.append(.init(trigger: t, action: a))
            case (nil, nil): break
            }
        }
    }

    func addDraft(_ t: Trigger) {
        if drafts.contains(t) || bindings.contains(where: { $0.trigger == t }) || t.mods.isEmpty && HardwareCode.defaults[t.key] != nil {
            say("「\(t.name)」已经在列表里了", bad: true); return
        }
        drafts.append(t); say("已加上「\(t.name)」，给它选个动作")
    }
    func removeRow(_ t: Trigger) {
        if drafts.contains(t) { drafts.removeAll { $0 == t } }
        bind(t, nil)
    }

    func addApp(_ url: URL) {
        guard let id = Bundle(url: url)?.bundleIdentifier else { say("这个应用没有标识，没法单独设置", bad: true); return }
        if !prefs.apps.contains(where: { $0.bundleID == id }) {
            edit { $0.apps.append(AppRule(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), scroll: $0.scroll)) }
        }
        scope = id
    }

    func removeApp(_ id: String) {
        if scope == id { scope = nil }
        edit { $0.apps.removeAll { $0.bundleID == id } }
    }

    /// 录下一次按键。`slot` 标明是哪一处在等，界面只亮那一处；10 秒没等到就说明原因。
    func record(_ slot: String, _ done: @escaping (Trigger) -> Void) {
        recordTimeout?.cancel()
        recording = slot
        say("请按键，⎋ 取消")
        input.record { [weak self] t in
            DispatchQueue.main.async {
                guard let self, self.recording == slot else { return }
                self.cancelRecording()
                if t.key == .keyboard(53), t.mods.isEmpty { self.say("已取消") } else { self.say("录到 \(t.name)"); done(t) }
            }
        }
        recordTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, let self, self.recording == slot else { return }
            self.cancelRecording()
            self.say(IsSecureEventInputEnabled() ? "没录到。有程序正在输入密码，系统不让别人看键盘，关掉它再试" : "没录到按键。左键和右键不能录，其他键请再试一次", bad: true)
        }
    }
    func cancelRecording() { recordTimeout?.cancel(); recording = nil; input.record(nil) }

    func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            let status = SMAppService.mainApp.status
            if on, status == .requiresApproval {
                say("还差一步：在打开的「登录项」里允许 G49SE", bad: true)
                SMAppService.openSystemSettingsLoginItems()
            } else { say(on ? "以后开机自动在后台启动" : "以后开机不再自动启动") }
        } catch { say("开机启动没设上：\(error.localizedDescription)", bad: true) }
        startsAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: 窗口开关

    /// 只有窗口开着才连鼠标、画曲线；关掉后只剩滚轮与按键在后台。
    func windowShown(_ shown: Bool) {
        guard shown != open else { return }
        open = shown
        if shown {
            let trail = trail
            input.setTrace { [weak self] t in
                trail.add(t)
                if case .tick = t { DispatchQueue.main.async { self?.markScrolling() } }
                if case .press(let trigger, let action) = t {
                    let text = trigger.name + (action.map { " → " + $0.name } ?? "")
                    DispatchQueue.main.async { self?.lastPress = text }
                }
            }
            if service.isPermitted {
                attached = false
                if link == .needsPermission { link = .searching }
                service.start()
                // 切回来时先沿用上次的画面；一秒还没连上才说没找到，免得每次都闪一下。
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if let self, self.open, !self.attached { self.link = .searching }
                }
            } else { link = .needsPermission }
            pollTask = Task { [weak self] in
                var n = 0
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard let self, !Task.isCancelled else { return }
                    n += 1
                    if self.link == .ready, !self.saving, self.saveTask == nil { await self.refresh(battery: n % 20 == 0) }
                }
            }
        } else {
            input.setTrace(nil); cancelRecording()
            pollTask?.cancel(); pressed = 0; direct = 0; keyed = 0
            releaseIfIdle()
        }
    }

    private func markScrolling() {
        scrolling = true
        scrollTask?.cancel()
        scrollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !Task.isCancelled, self.trail.snapshot(since: GlideTrail.now() - 1700).frames.isEmpty { self.scrolling = false; return }
            }
        }
    }

    // MARK: 鼠标硬件

    private func handle(_ e: MouseEvent) {
        switch e {
        case .attached: attached = true; load()
        case .detached: attached = false; link = .searching; battery = nil; pressed = 0; loadTask?.cancel()
        case .buttons(let b):
            direct = b
            pressed = direct | keyed
            // 看到原始侧键信号，说明鼠标回到了出厂按键表（比如在别的电脑上重置过），重新写。
            if b & 0x18 != 0 { syncKeys(force: true) }
        case .rate(let hz): if hz > peakRate { peakRate = min(hz, hardware.polling.hertz) }
        case .output(let o):
            keyed = bits(of: o)
            pressed = direct | keyed
            if keyed & 0x3C != 0, let k = Self.slots.first(where: { HardwareCode.table(prefs.bindings)[$0.0] == o })?.0 {
                lastPress = k.name + " → " + (bindings.first { $0.trigger == Trigger(k) }?.action ?? HardwareCode.defaults[k]!).name
            }
        case .stage(let i): if !saving { hardware.active = i }
        }
    }

    private static let slots: [(Key, KeySlot)] = [(.middle, .middle), (.forward, .forward), (.back, .back), (.dpi, .dpi)]

    /// 这个按键的动作此刻存在鼠标里，还是靠软件。
    func inMouse(_ t: Trigger) -> Bool { t.mods.isEmpty && Self.slots.contains { $0.0 == t.key } && HardwareCode.stored(t.key, prefs.bindings) != nil }

    private func keyText(_ t: [Key: [UInt8]]) -> String { Self.slots.map { t[$0.0]!.map { String(format: "%02x", $0) }.joined() }.joined(separator: " ") }

    /// 软件在后台启动（开机、升级）时，鼠标里的按键若与设置不一致，就连一下、写完即断，不等用户打开窗口。
    private func syncKeysInBackground() {
        guard !open, service.isPermitted, UserDefaults.standard.string(forKey: Self.writtenKey) != keyText(HardwareCode.table(prefs.bindings)) else { return }
        service.start()
    }

    /// 窗口不在用、也没有正在写的东西，才断开鼠标。写到一半绝不断。
    private func releaseIfIdle() {
        guard !open, keyTask == nil, saveTask == nil, !saving else { return }
        loadTask?.cancel(); service.stop()
    }

    /// 让鼠标里的按键表跟上当前设置；已经一致就什么都不做。鼠标没连上时，下次连上会补写。
    /// 按键表读不回来，所以记住上次写了什么；`force` 用于发现鼠标被重置过。
    private func syncKeys(force: Bool = false) {
        guard keyTask == nil, link == .ready else { return }
        let table = HardwareCode.table(prefs.bindings), text = keyText(table)
        guard force || UserDefaults.standard.string(forKey: Self.writtenKey) != text else { releaseIfIdle(); return }
        let keys = Dictionary(uniqueKeysWithValues: Self.slots.map { ($0.1, table[$0.0]!) })
        keyTask = Task { [weak self] in
            guard let self else { return }
            var ok = false
            do {
                try await self.service.run { try $0.storeKeys(keys) }
                UserDefaults.standard.set(text, forKey: Self.writtenKey)
                ok = true
            } catch { self.say("按键没存进鼠标：\(Self.explain(error))", bad: true) }
            self.keyTask = nil
            // 写的过程中又改了就接着写；没有则在后台模式下断开。
            if ok { self.syncKeys() } else { self.releaseIfIdle() }
        }
    }

    /// 存在鼠标里的动作发出来时，对回是哪个键，让图上亮起来。
    private func bits(of output: [UInt8]?) -> UInt8 {
        guard let output else { return 0 }
        let t = HardwareCode.table(prefs.bindings)
        return (t[.forward] == output ? 0x10 : 0) | (t[.back] == output ? 0x08 : 0) | (t[.middle] == output ? 0x04 : 0) | (t[.dpi] == output ? 0x20 : 0)
    }

    private func load() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                do {
                    let m = try await self.service.run { try $0.load() }
                    self.accept(m)
                    if !FileManager.default.fileExists(atPath: self.originalURL.path) {
                        do {
                            try FileManager.default.createDirectory(at: self.originalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try JSONEncoder().encode(m).write(to: self.originalURL, options: .atomic)
                        } catch { self.say("鼠标最初的设置没备份上：\(error.localizedDescription)", bad: true) }
                    }
                    self.link = .ready
                    self.syncKeys()
                    self.battery = try? await self.service.run { try $0.battery() }
                    return
                } catch MouseError.wrongModel { self.link = .wrongModel; return
                } catch MouseError.asleep { self.link = .asleep
                } catch { self.link = .searching }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
    }

    private func accept(_ m: Memory) {
        memory = m; hardware = m.settings; lamps = m.lamps
    }

    /// 用鼠标上的 DPI 键换档后，界面要跟上；顺带更新电量。
    private func refresh(battery wantBattery: Bool) async {
        guard let m = try? await service.run({ try $0.load() }), saveTask == nil, !saving else { return }
        if m != memory { accept(m) }
        if wantBattery { battery = (try? await service.run { try $0.battery() }) ?? battery }
    }

    /// 改鼠标：界面立刻变，停手 0.3 秒后写入并回读核对。`done` 为假表示还在拖。
    func editHardware(done: Bool = true, _ change: (inout PointerSettings) -> Void) {
        guard link == .ready else { say("鼠标没连上，改不了。动一下鼠标再试", bad: true); return }
        let before = hardware
        change(&hardware)
        if before.polling != hardware.polling { peakRate = 0 }
        saveTask?.cancel()
        saveTask = nil
        guard done else { saveTask = Task {}; return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await self?.save()
            self?.releaseIfIdle()
        }
    }

    private func save() async {
        guard let before = memory, before.settings != hardware else { saveTask = nil; return }
        while saving { try? await Task.sleep(nanoseconds: 50_000_000) }
        let want = hardware
        saving = true; say("正在写入鼠标…")
        do {
            let after = try await service.run { try $0.store(want) }
            history.append(.hardware(before)); if history.count > 50 { history.removeFirst() }
            saving = false
            if hardware == want { saveTask = nil; accept(after) } else { memory = after }
            say("已写入鼠标，回读一致")
        } catch {
            saving = false; saveTask = nil
            hardware = before.settings
            say(Self.explain(error), bad: true)
            load()
        }
    }

    func undo() {
        guard canUndo, let last = history.popLast() else { return }
        switch last {
        case .prefs(let p):
            prefs = p; input.update(p)
            if !p.apps.contains(where: { $0.bundleID == scope }) { scope = nil }
            persist("已撤销")
        case .hardware(let m): restore(m, "已撤销，鼠标已恢复")
        }
    }

    var original: Memory? { (try? Data(contentsOf: originalURL)).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } }
    var differsFromOriginal: Bool { link == .ready && memory != nil && original != memory }

    func restoreOriginal() {
        guard let o = original, let now = memory else { return }
        history.append(.hardware(now))
        restore(o, "鼠标已恢复到最初的设置")
    }

    private func restore(_ m: Memory, _ done: String) {
        saveTask?.cancel(); saveTask = nil
        saving = true; say("正在写入鼠标…")
        Task {
            do { accept(try await service.run { try $0.restore(m) }); saving = false; say(done) } catch {
                saving = false; say(Self.explain(error), bad: true); load()
            }
            releaseIfIdle()
        }
    }

    func say(_ text: String, bad: Bool = false) { note = Note(text: text, bad: bad) }

    private static func explain(_ e: Error) -> String {
        switch e as? MouseError {
        case .asleep: "鼠标睡着了，没写进去。动一下鼠标再试"
        case .notConnected: "鼠标断开了，没写进去"
        case .verifyFailed: "写入后读回来不一致，已显示鼠标里的真实设置"
        default: "没写进去，已显示鼠标里的真实设置"
        }
    }
}

/// 真机服务与演示服务的共同面。
protocol MouseService: AnyObject {
    var isPermitted: Bool { get }
    func start()
    func stop()
    func run<T>(_ work: @escaping (Mouse) throws -> T) async throws -> T
}
extension HIDService: MouseService { var isPermitted: Bool { Self.permitted } }

#if DEBUG
/// 界面走查用：不碰真鼠标。
final class DemoService: MouseService {
    let sim = SimulatedMouse(), state: String, onEvent: (MouseEvent) -> Void
    init(state: String, onEvent: @escaping (MouseEvent) -> Void) {
        self.state = state; self.onEvent = onEvent
        sim.asleep = state == "asleep"
        if state == "model" { sim.header[10] = 0x33 }
    }
    var isPermitted: Bool { state != "locked" }
    func start() { if state != "absent" { onEvent(.attached) }; if state == "side" { onEvent(.buttons(0x10)) } }
    func stop() {}
    func run<T>(_ work: @escaping (Mouse) throws -> T) async throws -> T { try work(Mouse(link: sim)) }
}
#endif
