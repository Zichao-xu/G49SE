import Foundation

/// 动作在鼠标按键表里的 3 字节写法。能写出来的就存进鼠标，换电脑、关软件都有效；写不出来的才由软件接手。
/// 编码依据官方驱动的对照表：10 鼠标键 · 13 换档 · 20 键盘键 · 30 多媒体键（HID 消费类键码，低字节在前）· A0 无动作。
public enum HardwareCode {
    /// Mac 键码 → HID 键码。
    private static let hid: [UInt16: UInt8] = {
        var t: [UInt16: UInt8] = [:]
        let letters: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        for (i, k) in letters.enumerated() { t[k] = UInt8(4 + i) }
        for (i, k) in [UInt16]([18, 19, 20, 21, 23, 22, 26, 28, 25, 29]).enumerated() { t[k] = UInt8(0x1E + i) }
        for (i, k) in [UInt16]([36, 53, 51, 48, 49, 27, 24, 33, 30, 42]).enumerated() { t[k] = UInt8(0x28 + i) }
        for (i, k) in [UInt16]([41, 39, 50, 43, 47, 44]).enumerated() { t[k] = UInt8(0x33 + i) }
        for (i, k) in [UInt16]([122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]).enumerated() { t[k] = UInt8(0x3A + i) }
        for (i, k) in [UInt16]([105, 107, 113, 106, 64]).enumerated() { t[k] = UInt8(0x68 + i) }
        for (i, k) in [UInt16]([115, 116, 117, 119, 121, 124, 123, 125, 126]).enumerated() { t[k] = UInt8(0x4A + i) }
        t[76] = 0x58
        return t
    }()

    private static let media: [MediaAction: UInt16] = [.playPause: 0xCD, .next: 0xB5, .previous: 0xB6, .mute: 0xE2, .volumeUp: 0xE9, .volumeDown: 0xEA,
                                                       .brightnessUp: 0x6F, .brightnessDown: 0x70]

    /// 这些系统功能就是系统快捷键；用户改过或关掉了对应快捷键时返回 nil，改由软件执行。
    private static func shortcut(_ a: SystemAction) -> Action? {
        func intact(_ id: String) -> Bool {
            guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"), let k = all[id] as? [String: Any] else { return true }
            return k["enabled"] as? Bool == true && k["value"] == nil
        }
        switch a {
        case .missionControl where intact("32"): return .shortcut(key: 126, mods: .control)
        case .appWindows where intact("33"): return .shortcut(key: 125, mods: .control)
        case .showDesktop where intact("36"): return .shortcut(key: 103, mods: [])
        case .lockScreen: return .shortcut(key: 12, mods: [.control, .command])
        default: return nil
        }
    }

    public static func bytes(_ a: Action) -> [UInt8]? {
        switch a {
        case .shortcut(let k, let m): return hid[k].map { [0x20, m.rawValue, $0] }
        case .media(let m): return media[m].map { [0x30, UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        case .mouse(0): return [0x10, 1, 0]
        case .mouse(1): return [0x10, 2, 0]
        case .mouse(2): return [0x10, 4, 0]
        case .mouse: return nil   // 后退、前进键从这个接收器发出来 macOS 不认，得由软件补发
        case .dpi(let s): return [0x13, s.rawValue, 0]
        case .system(let s): return shortcut(s).flatMap(bytes)
        case .nothing: return [0xA0, 0, 0]
        case .scroll, .open, .script: return nil
        }
    }

    /// 没有另设时各键做什么。侧键原样发出 macOS 收不到，所以默认用系统通用的 ⌘] 与 ⌘[。
    public static let defaults: [Key: Action] = [.forward: .shortcut(key: 30, mods: .command), .back: .shortcut(key: 33, mods: .command),
                                                 .middle: .mouse(2), .dpi: .dpi(.loop)]

    /// 交给软件时鼠标改发的信号：F19 / F18 / F20。中键不用转，系统本来就认得。
    static let relays: [Key: (bytes: [UInt8], keycode: UInt16)] = [.forward: ([0x20, 0, 0x6E], 80), .back: ([0x20, 0, 0x6D], 79), .dpi: ([0x20, 0, 0x6F], 90)]

    /// 某个键此刻写进鼠标的内容。同一个键还配了带修饰键的动作时必须走软件，否则软件看不到它被按下。
    public static func stored(_ key: Key, _ bindings: [Binding]) -> [UInt8]? {
        let plain = bindings.first { $0.trigger == Trigger(key) }?.action ?? defaults[key]
        let hasCombo = bindings.contains { $0.trigger.key == key && !$0.trigger.mods.isEmpty }
        // 中键原样点击时系统本来就看得见，配了组合也不用转。
        if hasCombo, !(key == .middle && plain == .mouse(2)) { return nil }
        return plain.flatMap(bytes)
    }

    /// 各键最终写进鼠标的 3 字节。
    public static func table(_ bindings: [Binding]) -> [Key: [UInt8]] {
        defaults.keys.reduce(into: [:]) { t, k in t[k] = stored(k, bindings) ?? relays[k]?.bytes ?? [0x10, 4, 0] }
    }
}
