import Foundation

// 红龙 G49SE 的配置协议。编码依据：官方 Windows 驱动「G49_SE中英文驱动58A」的反汇编，
// 并与真机读回的数据逐项核对。

public enum Command: UInt8 {
    case begin = 0x01, commit = 0x02
    case readHeader = 0x03
    case readConfig = 0x05, writeConfig = 0x06
    case readKeys = 0x07, writeKeys = 0x09
    case battery = 0x1A, ready = 0xAA
}

/// 64 字节报文：04 · 校验(2) · 命令 · 长度 · 偏移(2) · 状态 · 数据。
public enum Frame {
    public static let size = 64
    public static let report: UInt8 = 0x04
    /// 无线链路每帧最多带 24 字节数据（鼠标自报，驱动同值）。
    public static let chunk = 24

    public static func make(_ cmd: Command, length: Int = 0, offset: Int = 0, payload: [UInt8] = []) -> [UInt8] {
        precondition(payload.count <= chunk && length <= chunk && offset <= 0xFFFF)
        var f = [UInt8](repeating: 0, count: size)
        f[0] = report
        f[3] = cmd.rawValue
        f[4] = UInt8(length)
        f[5] = UInt8(offset & 0xFF)
        f[6] = UInt8(offset >> 8)
        f.replaceSubrange(8..<(8 + payload.count), with: payload)
        let sum = f[3...].reduce(0) { $0 + Int($1) }
        f[1] = UInt8(sum & 0xFF)
        f[2] = UInt8((sum >> 8) & 0xFF)
        return f
    }
}

/// DPI 与传感器编码互换。5000 以下每级 50，以上每级 100。
public enum DPI {
    /// 上限取产品公开规格 8000；芯片编码本身能写到更高，但厂家没有承诺。
    public static let range = 50...8000
    static let knee = 5000

    public static func step(at dpi: Int) -> Int { dpi >= knee ? 100 : 50 }

    public static func snap(_ dpi: Int) -> Int {
        let v = min(max(dpi, range.lowerBound), range.upperBound)
        let s = v > knee ? 100 : 50
        return Int((Double(v) / Double(s)).rounded()) * s
    }

    public static func code(_ dpi: Int) -> UInt8 {
        let d = snap(dpi)
        return UInt8(d <= knee ? d / 50 - 1 : d / 100 + 49)
    }

    public static func value(_ code: UInt8) -> Int {
        let c = Int(code)
        return c <= 99 ? (c + 1) * 50 : (c - 49) * 100
    }
}

/// 按键表里可改的位置。每键 3 字节：类别 · 参数 · 参数。
public enum KeySlot: Int, CaseIterable, Codable { case middle = 1, forward = 3, back = 4, dpi = 5 }

public enum PollingRate: UInt8, CaseIterable, Codable {
    case hz125, hz250, hz500, hz1000
    public var hertz: Int { [125, 250, 500, 1000][Int(rawValue)] }
}

/// 界面能改的全部设置。其余字节（灯光、休眠、消抖）一律原样保留。
public struct PointerSettings: Equatable, Codable {
    public var stages: [Int]
    public var active: Int
    public var polling: PollingRate
    /// 离桌面多高还能追踪。关 = 1 毫米，开 = 2 毫米；垫了脚贴要开。
    public var highLift: Bool
    /// 滤掉传感器的细碎抖动（官方叫「波纹」）。
    public var steady: Bool

    public init(stages: [Int], active: Int, polling: PollingRate, highLift: Bool = false, steady: Bool = false) {
        self.stages = stages; self.active = active; self.polling = polling; self.highLift = highLift; self.steady = steady
    }
}

public enum MouseError: Error, Equatable {
    case notConnected, asleep, rejected(UInt8), wrongModel, unexpectedData, verifyFailed, io(Int32)
}

/// 鼠标参数区的原始副本，负责在字节与 PointerSettings 之间换算。
public struct Memory: Equatable, Codable {
    public static let configSize = 86
    static let pollingAt = 11, activeAt = 12, stagesAt = 14, stageStride = 9, liftAt = 82, steadyAt = 84
    public static let stageCount = 5
    public var config: [UInt8]

    public init(config: [UInt8]) throws {
        guard config.count == Self.configSize,
              config[Self.pollingAt] <= 3, config[Self.activeAt] < Self.stageCount
        else { throw MouseError.unexpectedData }
        self.config = config
    }

    private static func at(_ stage: Int) -> Int { stagesAt + stage * stageStride }

    public var settings: PointerSettings {
        PointerSettings(stages: (0..<Self.stageCount).map { DPI.value(config[Self.at($0) + 2]) },
                 active: Int(config[Self.activeAt]),
                 polling: PollingRate(rawValue: config[Self.pollingAt])!,
                 highLift: config[Self.liftAt] == 1, steady: config[Self.steadyAt] == 1)
    }

    /// 每档指示灯颜色（只读）。
    public var lamps: [[UInt8]] {
        (0..<Self.stageCount).map { let o = Self.at($0) + 6; return Array(config[o..<o + 3]) }
    }

    /// 只改与现值不同的项，未动的字节一个都不碰。
    public func applying(_ s: PointerSettings) -> Memory {
        var m = self
        let now = settings
        m.config[Self.pollingAt] = s.polling.rawValue
        m.config[Self.activeAt] = UInt8(s.active)
        if s.highLift != now.highLift { m.config[Self.liftAt] = s.highLift ? 1 : 0 }
        if s.steady != now.steady { m.config[Self.steadyAt] = s.steady ? 1 : 0 }
        for i in 0..<Self.stageCount where s.stages[i] != now.stages[i] {
            let dpi = DPI.snap(s.stages[i]), o = Self.at(i)
            m.config[o + 2] = DPI.code(dpi)
            m.config[o + 3] = DPI.code(dpi)
            m.config[o + 4] = UInt8(dpi & 0xFF)
            m.config[o + 5] = UInt8(dpi >> 8)
        }
        return m
    }
}
