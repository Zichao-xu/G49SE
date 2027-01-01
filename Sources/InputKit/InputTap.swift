import AppKit
import CoreGraphics
import QuartzCore

/// 给界面看的实时动静，只在窗口打开时产生。
public enum Trace {
    /// 滚轮拨了一格 / 平滑后输出了一帧。单位像素，时间毫秒。
    case tick(time: Double, pixels: Double)
    case glide(time: Double, pixels: Double)
    case press(Trigger, Action?)
}

/// 接管鼠标滚轮与按键。触控板、妙控鼠标的连续滚动一律原样放行。
/// 事件处理全在自己的线程上；没有滚动时刷新时钟停掉，空闲不耗电。
public final class InputTap: NSObject {
    public static var permitted: Bool { AXIsProcessTrusted() }
    public static func requestPermission() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    private var thread: Thread!
    private var tap: CFMachPort?
    private var link: CADisplayLink?
    private var linkObservers: [NSObjectProtocol] = []
    private let lock = NSLock()

    // 以下由锁保护：界面线程写，事件线程读。
    private var prefs = Prefs()
    private var front: String?
    private var trace: ((Trace) -> Void)?
    private var recorder: ((Trigger) -> Void)?

    // 以下只在事件线程上用。
    private var engine = ScrollEngine()
    private var current = ScrollPrefs()
    private var held: Set<Key> = []
    /// 按下时被接管的键 → 当时的动作。松开按同一动作收尾，中途切应用也不会卡键。
    private var captured: [Key: Action] = [:]
    private var appCache: [pid_t: String] = [:]
    private var repeating: (ScrollDirection, Timer)?

    public override init() {
        super.init()
        thread = Thread {
            let keep = Port()
            RunLoop.current.add(keep, forMode: .common)
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = "G49SE.Input"
        thread.qualityOfService = .userInteractive
        thread.start()
        front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            self?.locked { $0.front = id }
        }
    }

    private func locked<T>(_ f: (InputTap) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(self) }
    private final class Box: NSObject { let run: () -> Void; init(_ r: @escaping () -> Void) { run = r } }
    @objc private func execute(_ b: Box) { b.run() }
    private func onThread(wait: Bool = false, _ f: @escaping () -> Void) { perform(#selector(execute(_:)), on: thread, with: Box(f), waitUntilDone: wait) }

    public func update(_ p: Prefs) { locked { $0.prefs = p } }
    public func setTrace(_ f: ((Trace) -> Void)?) { locked { $0.trace = f } }
    /// 录制下一个按键（鼠标键或键盘键），录到的那次不会传给别的程序。
    public func record(_ f: ((Trigger) -> Void)?) { locked { $0.recorder = f } }

    public private(set) var running = false

    /// 返回 false 表示系统没给权限。须在主线程调用。
    @discardableResult
    public func start() -> Bool {
        guard !running, Self.permitted else { return running }
        var ok = false
        onThread(wait: true) { [self] in
            // 只挂会话端这一个点：抢在系统快捷键之前，也已经知道光标下是哪个程序。
            // 不要挪到「已标注」端：实测同一格滚轮在那里有时会送来两次，滚动会多出约一半。
            let types: [CGEventType] = [.scrollWheel, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .keyDown, .keyUp]
            let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                      eventsOfInterest: types.reduce(0) { $0 | 1 << $1.rawValue }, callback: { _, type, e, c in
                Unmanaged<InputTap>.fromOpaque(c!).takeUnretainedValue().handle(type, e)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            guard let t else { return }
            tap = t
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
            ok = true
        }
        running = ok
        if ok { attachClock() }
        return ok
    }

    public func stop() {
        guard running else { return }
        running = false
        linkObservers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        linkObservers = []
        onThread(wait: true) { [self] in
            link?.invalidate(); link = nil
            removeTap(); engine.cancel(); captured = [:]; held = []; endRepeat()
        }
    }

    private func removeTap() {
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t); tap = nil
    }

    // MARK: 时钟

    /// 跟随主屏刷新率；换屏或唤醒后重建，否则会停在旧屏幕的节奏上。
    private func attachClock() {
        rebuildClock()
        let again: (Notification) -> Void = { [weak self] _ in self?.rebuildClock() }
        linkObservers = [
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: again),
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: again),
        ]
    }

    private func rebuildClock() {
        let screen = NSScreen.screens.max { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }
        let new = screen?.displayLink(target: self, selector: #selector(beat))
        onThread { [self] in
            link?.invalidate()
            link = new
            new?.isPaused = engine.isIdle
            new?.add(to: .current, forMode: .common)
        }
    }

    private static func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6 }

    @objc private func beat() {
        emit(engine.frame(at: Self.now(), glide: current.feel.glide))
        if engine.isIdle { link?.isPaused = true }
    }

    private func emit(_ frames: [ScrollFrame]) {
        guard !frames.isEmpty else { return }
        var flags = CGEventSource.flagsState(.combinedSessionState)
        // 用作滚动功能键的修饰键不再传给程序，否则 ⌘ 加速会变成缩放。
        for case .modifier(let m)? in [current.boost, current.sideways, current.precise] { flags.subtract(m.flags) }
        let trace = locked { $0.trace }
        for f in frames {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(f.y), wheel2: Int32(f.x), wheel3: 0) else { continue }
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            if current.trackpad {
                e.setIntegerValueField(.scrollWheelEventScrollPhase, value: f.phase.rawValue)
                e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: f.momentum.rawValue)
            } else if f.x == 0 && f.y == 0 { continue }
            e.setIntegerValueField(.eventSourceUserData, value: ownMark)
            e.flags = flags
            e.post(tap: .cgSessionEventTap)
            trace?(.glide(time: Self.now(), pixels: Double(f.y != 0 ? f.y : f.x)))
        }
    }

    // MARK: 事件

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(e)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            captured = [:]; held = []
            return pass
        }
        if e.getIntegerValueField(.eventSourceUserData) == ownMark { return pass }
        switch type {
        case .scrollWheel: return scroll(e) ? nil : pass
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            return button(type, e, Int(e.getIntegerValueField(.mouseEventButtonNumber))) ? nil : pass
        case .keyDown, .keyUp:
            return key(type == .keyDown, e) ? nil : pass
        default: return pass
        }
    }

    private func isHeld(_ k: Key?, _ flags: CGEventFlags) -> Bool {
        switch k {
        case nil: return false
        case .modifier(let m)?: return Mods(flags).isSuperset(of: m)
        case let k?: return held.contains(k)
        }
    }

    private func bundle(_ pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        if let b = appCache[pid] { return b }
        let b = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        if appCache.count > 200 { appCache = [:] }
        appCache[pid] = b
        return b
    }

    /// 返回 true 表示原事件已被接管。
    private func scroll(_ e: CGEvent) -> Bool {
        guard e.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return false }
        let target = bundle(pid_t(e.getIntegerValueField(.eventTargetUnixProcessID)))
        let (p, trace) = locked { ($0.prefs.scroll(for: target), $0.trace) }
        var y = e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) * 10
        var x = e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) * 10
        trace?(.tick(time: Self.now(), pixels: y != 0 ? y : x))
        if p.reverseVertical { y = -y }
        if p.reverseHorizontal { x = -x }
        if isHeld(p.sideways, e.flags) { swap(&x, &y) }
        let boost = isHeld(p.boost, e.flags) ? 4.0 : 1
        let precise = isHeld(p.precise, e.flags)
        let glideY = p.smoothVertical && !precise && y != 0, glideX = p.smoothHorizontal && !precise && x != 0

        if glideX || glideY {
            current = p
            emit(engine.input(x: glideX ? ScrollEngine.distance(x, p.feel) * boost : 0,
                              y: glideY ? ScrollEngine.distance(y, p.feel) * boost : 0, at: Self.now()))
            if let link { link.isPaused = false } else { return false }
            if glideY { y = 0 }
            if glideX { x = 0 }
            if x == 0 && y == 0 { return true }
        }
        // 没开平滑的方向：保持一格一格，只改方向和倍数。
        func set(_ v: Double, _ line: CGEventField, _ point: CGEventField, _ fixed: CGEventField) {
            let v = v * boost
            e.setIntegerValueField(line, value: v == 0 ? 0 : Int64((v < 0 ? -1 : 1) * max(1, (abs(v) / 10).rounded())))
            e.setDoubleValueField(fixed, value: v / 10)
            e.setIntegerValueField(point, value: Int64(v.rounded()))
        }
        set(y, .scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1)
        set(x, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2)
        return false
    }

    private func button(_ type: CGEventType, _ e: CGEvent, _ n: Int) -> Bool {
        if type == .otherMouseDragged {
            guard case .mouse(let to)? = captured[.button(n)] else { return captured[.button(n)] != nil }
            Self.rewrite(e, to, down: nil); return false
        }
        let down = type == .otherMouseDown
        let taken = press(.button(n), Mods(e.flags), down: down)
        if case .mouse(let to)? = taken { Self.rewrite(e, to, down: down); return false }
        return taken != nil
    }

    private func key(_ down: Bool, _ e: CGEvent) -> Bool {
        let code = UInt16(e.getIntegerValueField(.keyboardEventKeycode))
        // 接收器在系统里是第三方通用键盘（40～42）；苹果键盘是别的编号，它自己的 F18/F19 不受影响。
        let fromMouse = (40...42).contains(e.getIntegerValueField(.keyboardEventKeyboardType))
        if fromMouse, let k = HardwareCode.relays.first(where: { $0.value.keycode == code })?.key {
            if e.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
            let a = press(k, Mods(e.flags), down: down)
            if case .mouse(let n)? = a { postButton(n, down: down, flags: e.flags) }
            return true
        }
        if down, e.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return captured[.keyboard(code)] != nil }
        let taken = press(.keyboard(code), Mods(e.flags), down: down)
        if case .mouse(let n)? = taken { postButton(n, down: down, flags: e.flags) }
        return taken != nil
    }

    /// 统一的按键判定。返回接管它的动作；nil 表示放行。
    private func press(_ k: Key, _ mods: Mods, down: Bool) -> Action? {
        if !down {
            held.remove(k)
            guard let a = captured.removeValue(forKey: k) else { return nil }
            if case .scroll = a { endRepeat() }
            Performer.perform(a, down: false)
            return a
        }
        let (prefs, app, trace, recorder) = locked { s -> (Prefs, String?, ((Trace) -> Void)?, ((Trigger) -> Void)?) in
            defer { s.recorder = nil }
            return (s.prefs, s.front, s.trace, s.recorder)
        }
        let t = Trigger(k, mods)
        if let recorder { captured[k] = .nothing; recorder(t); return .nothing }
        let s = prefs.scroll(for: app)
        if [s.boost, s.sideways, s.precise].contains(k) { held.insert(k); captured[k] = .nothing; return .nothing }
        // 转接来的键没有「原样放行」可言，没配这个组合就做它平时的事。
        let a = prefs.bindings.first { $0.trigger == t }?.action
            ?? (HardwareCode.relays[k] == nil ? nil : prefs.bindings.first { $0.trigger == Trigger(k) }?.action ?? HardwareCode.defaults[k])
        if case .button = k { trace?(.press(t, a)) }
        guard let a else { return nil }
        captured[k] = a
        if case .scroll(let d) = a { beginRepeat(d) } else { Performer.perform(a, down: true) }
        return a
    }

    private static func rewrite(_ e: CGEvent, _ n: Int, down: Bool?) {
        let kinds: [CGEventType] = n == 0 ? [.leftMouseDown, .leftMouseUp, .leftMouseDragged]
            : n == 1 ? [.rightMouseDown, .rightMouseUp, .rightMouseDragged] : [.otherMouseDown, .otherMouseUp, .otherMouseDragged]
        e.type = kinds[down == nil ? 2 : down! ? 0 : 1]
        e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(n))
        if down != nil { e.setIntegerValueField(.mouseEventClickState, value: 1) }
    }

    private func postButton(_ n: Int, down: Bool, flags: CGEventFlags) {
        let at = CGEvent(source: nil)?.location ?? .zero
        guard let e = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: at, mouseButton: .center) else { return }
        Self.rewrite(e, n, down: down)
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData, value: ownMark)
        e.post(tap: .cgSessionEventTap)
    }

    /// 绑成「滚动」的键：按住就一直滚，走同一套平滑。
    private func beginRepeat(_ d: ScrollDirection) {
        endRepeat()
        let app = locked { $0.front }
        current = locked { $0.prefs.scroll(for: app) }
        let fire = { [weak self] in
            guard let self else { return }
            let v = 12.0 * self.current.feel.gain
            let (x, y): (Double, Double) = switch d { case .up: (0, v); case .down: (0, -v); case .left: (v, 0); case .right: (-v, 0) }
            self.emit(self.engine.input(x: x, y: y, at: Self.now()))
            self.link?.isPaused = false
        }
        fire()
        let t = Timer(timeInterval: 0.08, repeats: true) { _ in fire() }
        RunLoop.current.add(t, forMode: .common)
        repeating = (d, t)
    }

    private func endRepeat() { repeating?.1.invalidate(); repeating = nil }
}
