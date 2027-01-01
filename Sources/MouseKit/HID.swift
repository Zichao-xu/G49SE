import Foundation
import IOKit.hid

/// 鼠标主动报告的事，只在监听期间产生。
public enum MouseEvent: Equatable {
    case attached, detached
    /// 物理按键位图：1 左 2 右 4 中 8 后退 16 前进。
    case buttons(UInt8)
    /// 存在鼠标里的动作正在发出，用按键表的 3 字节写法表示；nil = 松开。
    case output([UInt8]?)
    /// 移动时实测的每秒上报次数。
    case rate(Int)
    /// 用鼠标上的 DPI 键换了档。
    case stage(Int)
}

/// 接收器的全部 HID 通信。所有 IOKit 调用都在自己的线程上，界面线程不等鼠标。
/// 软件关闭或窗口收起时整个停掉，不占 CPU 也不耗鼠标的电。
public final class HIDService: NSObject, MouseLink {
    public static var permitted: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
    /// 弹出系统授权框；系统只弹一次，之后要去系统设置里开。
    public static func requestPermission() { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    private static let vendor = 0x320F
    /// 接收器 / 数据线直连（直连未在真机上验证）。
    private static let products = [0x226F, 0x226E]

    /// 等应答时用的专用循环模式：只收设备报告，不执行排队的其他任务，两次读写才不会穿插。
    private static let waiting = CFRunLoopMode("G49SE.waiting" as CFString)

    private let onEvent: (MouseEvent) -> Void
    private var thread: Thread!
    private var manager: IOHIDManager?
    private var config: IOHIDDevice?
    private var buffers: [IOHIDDevice: UnsafeMutablePointer<UInt8>] = [:]
    private var reply: [UInt8]?
    private var buttons: UInt8 = 0
    private var moves: [UInt64] = []
    private var lastRate: UInt64 = 0
    private var output: [UInt8]?

    public init(onEvent: @escaping (MouseEvent) -> Void) {
        self.onEvent = onEvent
        super.init()
        thread = Thread { 
            let keep = Port()
            RunLoop.current.add(keep, forMode: .default)
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = "G49SE.HID"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private final class Box: NSObject { let run: () -> Void; init(_ r: @escaping () -> Void) { run = r } }
    @objc private func execute(_ box: Box) { box.run() }
    private func onThread(_ work: @escaping () -> Void) {
        perform(#selector(execute(_:)), on: thread, with: Box(work), waitUntilDone: false)
    }

    public func run<T>(_ work: @escaping (Mouse) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            onThread { c.resume(with: Result { try work(Mouse(link: self)) }) }
        }
    }

    public func start() {
        onThread { [self] in
            guard manager == nil else { return }
            let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatchingMultiple(m, Self.products.map {
                [kIOHIDVendorIDKey: Self.vendor, kIOHIDProductIDKey: $0]
            } as CFArray)
            let me = Unmanaged.passUnretained(self).toOpaque()
            IOHIDManagerRegisterDeviceMatchingCallback(m, { c, _, _, d in
                Unmanaged<HIDService>.fromOpaque(c!).takeUnretainedValue().added(d)
            }, me)
            IOHIDManagerRegisterDeviceRemovalCallback(m, { c, _, _, d in
                Unmanaged<HIDService>.fromOpaque(c!).takeUnretainedValue().removed(d)
            }, me)
            IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            manager = m
        }
    }

    public func stop() {
        onThread { [self] in
            guard let m = manager else { return }
            for d in buffers.keys { close(d) }
            IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            manager = nil; config = nil; buttons = 0; moves = []
        }
    }

    private func has(_ d: IOHIDDevice, page: Int, usage: Int) -> Bool { IOHIDDeviceConformsTo(d, UInt32(page), UInt32(usage)) }

    private func added(_ d: IOHIDDevice) {
        guard buffers[d] == nil, IOHIDDeviceOpen(d, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return }
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        buffers[d] = buf
        let isConfig = has(d, page: 0xFF1C, usage: 0x92)
        if isConfig { config = d }
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(d, buf, 64, { c, _, dev, _, id, p, n in
            let s = Unmanaged<HIDService>.fromOpaque(c!).takeUnretainedValue()
            s.report(UInt8(id), UnsafeBufferPointer(start: p, count: n), fromConfig: dev == s.config.map { Unmanaged.passUnretained($0).toOpaque() })
        }, me)
        for mode in [CFRunLoopMode.defaultMode!, Self.waiting] { IOHIDDeviceScheduleWithRunLoop(d, CFRunLoopGetCurrent(), mode.rawValue) }
        if isConfig { onEvent(.attached) }
    }

    private func close(_ d: IOHIDDevice) {
        guard let buf = buffers.removeValue(forKey: d) else { return }
        IOHIDDeviceRegisterInputReportCallback(d, buf, 64, nil, nil)
        for mode in [CFRunLoopMode.defaultMode!, Self.waiting] { IOHIDDeviceUnscheduleFromRunLoop(d, CFRunLoopGetCurrent(), mode.rawValue) }
        IOHIDDeviceClose(d, IOOptionBits(kIOHIDOptionsTypeNone))
        buf.deallocate()
    }

    private func removed(_ d: IOHIDDevice) {
        close(d)
        if d == config { config = nil; onEvent(.detached) }
    }

    // 接收器有两个接口，报告编号各用各的。
    //   指针接口：1 鼠标 · 2 多媒体与换档通知 · 6 键盘
    //   配置接口：1 键盘（多一个保留字节） · 4 配置应答
    private func report(_ id: UInt8, _ r: UnsafeBufferPointer<UInt8>, fromConfig: Bool) {
        switch (fromConfig, id) {
        case (true, Frame.report) where r.count == Frame.size: reply = Array(r)
        case (true, 1) where r.count >= 4: emitKey(r[1], r[3...].first { $0 != 0 } ?? 0)
        case (false, 6) where r.count >= 3: emitKey(r[1], r[2...].first { $0 != 0 } ?? 0)
        case (false, 1) where r.count >= 6: pointer(r)
        case (false, 2) where r.count >= 3:
            // 高字节 10 = 换档通知，04 = 设置已保存通知；多媒体键码都在 03FF 以内。
            if r[2] == 0x04 { break }
            if r[2] == 0x10 { if r[1] < UInt8(Memory.stageCount) { onEvent(.stage(Int(r[1]))) } } else { emit(r[1] | r[2] == 0 ? nil : [0x30, r[1], r[2]]) }
        default: break
        }
    }

    private func emitKey(_ mods: UInt8, _ key: UInt8) { emit(key == 0 ? nil : [0x20, mods, key]) }
    private func emit(_ o: [UInt8]?) { if o != output { output = o; onEvent(.output(o)) } }

    private func pointer(_ r: UnsafeBufferPointer<UInt8>) {
        let b = r[1] & 0x1F
        if b != buttons { buttons = b; onEvent(.buttons(b)) }
        guard r[2] | r[3] | r[4] | r[5] != 0 else { return }
        // 取最近 0.25 秒内连续移动的报告算频率；中途停顿就重新开始。
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        if let last = moves.last, now - last > 40_000_000 { moves.removeAll(keepingCapacity: true) }
        moves.append(now)
        if let first = moves.first, now - first >= 250_000_000, now - lastRate >= 250_000_000 {
            onEvent(.rate(Int((Double(moves.count - 1) * 1e9 / Double(now - first)).rounded())))
            lastRate = now
            moves = [now]
        }
    }

    /// 只在 HID 线程上调用。
    public func exchange(_ frame: [UInt8], timeout: TimeInterval) throws -> [UInt8]? {
        guard let d = config else { throw MouseError.notConnected }
        reply = nil
        let r = IOHIDDeviceSetReport(d, kIOHIDReportTypeOutput, CFIndex(Frame.report), frame, frame.count)
        guard r == kIOReturnSuccess else { throw MouseError.io(r) }
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            CFRunLoopRunInMode(Self.waiting, 0.02, true)
            if let a = reply {
                if a[3] == frame[3], a[5] == frame[5], a[6] == frame[6] { return a }
                reply = nil
            }
        }
        return nil
    }
}
