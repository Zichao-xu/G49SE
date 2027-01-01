import Foundation

/// 一来一回的通道：真机走 HID，测试走模拟鼠标。
public protocol MouseLink: AnyObject {
    /// 发一帧，返回匹配的应答；超时返回 nil。
    func exchange(_ frame: [UInt8], timeout: TimeInterval) throws -> [UInt8]?
}

/// 读写鼠标内存。所有写入都回读核对。
public struct Mouse {
    let link: MouseLink
    public init(link: MouseLink) { self.link = link }

    /// 无线会丢包，鼠标也可能刚醒：每帧最多试 3 次。
    private func ask(_ cmd: Command, length: Int = 0, offset: Int = 0, payload: [UInt8] = [],
                     timeout: TimeInterval = 0.6) throws -> [UInt8] {
        let frame = Frame.make(cmd, length: length, offset: offset, payload: payload)
        for _ in 0..<3 {
            if let r = try link.exchange(frame, timeout: timeout) {
                guard r[7] == 0 else { throw MouseError.rejected(r[7]) }
                return r
            }
        }
        throw MouseError.asleep
    }

    private func read(_ cmd: Command, size: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        while out.count < size {
            let n = min(Frame.chunk, size - out.count)
            out += try ask(cmd, length: n, offset: out.count)[8..<8 + n]
        }
        return out
    }

    private func write(_ cmd: Command, _ data: [UInt8]) throws {
        for o in stride(from: 0, to: data.count, by: Frame.chunk) {
            let part = Array(data[o..<min(o + Frame.chunk, data.count)])
            _ = try ask(cmd, length: part.count, offset: o, payload: part)
        }
    }

    /// 等接收器和鼠标同步完。无线模式下每个阶段之间都要等，否则后面的命令会被收下却不生效。
    private func settle() throws {
        for _ in 0..<20 {
            if try ask(.ready)[8] == 0xFF { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw MouseError.asleep
    }

    /// 多个牌子共用同一个接收器编号，必须核对传感器型号；不符就拒绝，避免写坏别的鼠标。
    public func load() throws -> Memory {
        try settle()
        try identify()
        return try Memory(config: read(.readConfig, size: Memory.configSize))
    }

    /// 返回按键数。
    @discardableResult
    private func identify() throws -> Int {
        let h = try read(.readHeader, size: 34)
        guard h[0] == 0xAA, h[1] == 0x55, h[9] == 0x25, h[10] == 0x89 else { throw MouseError.wrongModel }
        return Int(h[5])
    }

    /// 把按键动作存进鼠标：以出厂表为底，只换给出的键；给空字典就是全部回到出厂。
    /// 命令 07 读到的永远是出厂表，当前生效的那份没有已知读法（官方驱动也从不回读），所以这里无法回读核对，
    /// 写成没有要看按键实际发出什么。
    public func storeKeys(_ keys: [KeySlot: [UInt8]]) throws {
        try settle()
        var table = try read(.readKeys, size: identify() * 3)
        guard table.count >= (KeySlot.allCases.map(\.rawValue).max()! + 1) * 3, keys.values.allSatisfy({ $0.count == 3 }) else { throw MouseError.unexpectedData }
        for (k, bytes) in keys { table.replaceSubrange(k.rawValue * 3..<k.rawValue * 3 + 3, with: bytes) }
        try session { try write(.writeKeys, table) }
    }

    /// 写入都在会话里：开始 → 等就绪 → 写 → 等就绪 → 提交，与官方驱动同序。
    private func session(_ body: () throws -> Void) throws {
        _ = try ask(.begin)
        do { try settle(); try body(); try settle() } catch {
            _ = try? ask(.commit)
            throw error
        }
        _ = try ask(.commit, timeout: 1.5)
    }

    public func battery() throws -> Int {
        let v = Int(try ask(.battery, length: 2)[8])
        guard v <= 100 else { throw MouseError.unexpectedData }
        return v
    }

    /// 改设置：先读出现状，只换目标字节。
    @discardableResult
    public func store(_ s: PointerSettings) throws -> Memory { try write { $0.applying(s) } }

    /// 恢复到某个时刻的原始数据，逐字节一致。
    @discardableResult
    public func restore(_ m: Memory) throws -> Memory { try write { _ in m } }

    /// 写入并回读；返回鼠标里的真实状态。
    private func write(_ change: (Memory) -> Memory) throws -> Memory {
        for _ in 0..<2 {
            let now = try load(), want = change(now)
            if want == now { return now }
            try session { try write(.writeConfig, want.config) }
            let after = try load()
            if after == want { return after }
        }
        throw MouseError.verifyFailed
    }
}

/// 内存里的假鼠标，给测试和界面走查用；帧的校验、分段、会话规则与真机一致。
public final class SimulatedMouse: MouseLink {
    public var header: [UInt8], config: [UInt8], factoryKeys: [UInt8]
    /// 当前生效的按键表。真机上读不出来，只能看按键实际发出什么。
    public private(set) var liveKeys: [UInt8]
    public var battery: UInt8 = 73
    /// 接下来丢掉几次应答 / 是否整个不理人 / 写入是否被悄悄忽略。
    public var drops = 0, asleep = false, ignoresWrites = false
    public private(set) var writes: [UInt8] = []
    private var session = false

    public init() {
        // 取自一只 G49SE 的真机读数（2027-01-02）。
        func b(_ s: String) -> [UInt8] { s.split(separator: " ").map { UInt8($0, radix: 16)! } }
        header = b("aa 55 00 00 20 2a 18 03 01 25 89 26 95 00 e4 00 00 05") + [UInt8](repeating: 0, count: 16)
        config = b("00 01 04 02 00 01 00 ff 00 00 00 03 02 00 01 00 07 07 90 01 ff 00 00 01 00 0f 0f 20 03 00 00 ff 01 00 1f 1f 40 06 00 ff 00 01 00 2f 2f 80 0c 00 ff ff 01 00 4f 4f 00 19 ff 00 ff")
            + [UInt8](repeating: 0, count: 18) + b("03 0a 03 0a 01 00 00 00 00")
        factoryKeys = b("10 01 00 10 04 00 10 02 00 10 10 00 10 08 00 13 03 00 a0 30 00 a0 31 00") + [UInt8](repeating: 0, count: 102)
        liveKeys = factoryKeys
    }

    public func exchange(_ f: [UInt8], timeout: TimeInterval) throws -> [UInt8]? {
        if asleep { return nil }
        if drops > 0 { drops -= 1; return nil }
        let sum = f[3...].reduce(0) { $0 + Int($1) }
        guard f.count == 64, f[0] == 4, Int(f[1]) | Int(f[2]) << 8 == sum else { return nil }
        let n = Int(f[4]), o = Int(f[5]) | Int(f[6]) << 8
        var r = [UInt8](repeating: 0, count: 64)
        r.replaceSubrange(0..<7, with: f[0..<7])
        func reply(_ src: [UInt8]) { r.replaceSubrange(8..<8 + n, with: src[o..<o + n]) }
        switch Command(rawValue: f[3]) {
        case .ready: r[8] = 0xFF
        case .begin: session = true
        case .commit: session = false
        case .readHeader: reply(header)
        case .readConfig: reply(config)
        case .readKeys: reply(factoryKeys)
        case .battery: r[8] = battery
        case .writeConfig, .writeKeys:
            guard session else { r[7] = 0xFF; return r }
            writes.append(f[3])
            if !ignoresWrites {
                if f[3] == Command.writeConfig.rawValue { config.replaceSubrange(o..<o + n, with: f[8..<8 + n]) }
                else { liveKeys.replaceSubrange(o..<o + n, with: f[8..<8 + n]) }
            }
        case nil: r[7] = 0xFF
        }
        return r
    }
}
