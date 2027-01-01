import CoreGraphics
import Foundation

/// 四个修饰键，位序与 HID 键盘报告一致（⌃⇧⌥⌘）。
public struct Mods: OptionSet, Codable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let control = Mods(rawValue: 1), shift = Mods(rawValue: 2), option = Mods(rawValue: 4), command = Mods(rawValue: 8)

    private static let table: [(Mods, CGEventFlags)] = [(.control, .maskControl), (.shift, .maskShift), (.option, .maskAlternate), (.command, .maskCommand)]
    public init(_ f: CGEventFlags) { self = Self.table.reduce(into: []) { if f.contains($1.1) { $0.insert($1.0) } } }
    public var flags: CGEventFlags { Self.table.reduce(into: []) { if contains($1.0) { $0.insert($1.1) } } }
}

/// 一个物理输入：鼠标键（0 起，2=中键 3=后退 4=前进）、键盘键，或单独的修饰键。
public enum Key: Codable, Hashable {
    case button(Int)
    case keyboard(UInt16)
    case modifier(Mods)

    public static let middle = Key.button(2), back = Key.button(3), forward = Key.button(4)
    /// 鼠标上的换档键。它不会以鼠标键的身份出现在系统里，这里给它一个不会撞的编号。
    public static let dpi = Key.button(90)
}

public struct Trigger: Codable, Hashable {
    public var key: Key
    public var mods: Mods
    public init(_ key: Key, _ mods: Mods = []) { self.key = key; self.mods = mods }
}

public enum SystemAction: String, Codable, CaseIterable { case missionControl, appWindows, showDesktop, launcher, lockScreen, sleepDisplay }
public enum MediaAction: Int, Codable, CaseIterable { case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7, playPause = 16, next = 17, previous = 18 }
public enum DPIStep: UInt8, Codable, CaseIterable { case up = 1, down = 2, loop = 3 }
public enum ScrollDirection: String, Codable, CaseIterable { case up, down, left, right }

public enum Action: Codable, Hashable {
    case shortcut(key: UInt16, mods: Mods)
    case mouse(Int)
    case scroll(ScrollDirection)
    case system(SystemAction)
    case media(MediaAction)
    /// 换 DPI 档，只有鼠标自己能做。
    case dpi(DPIStep)
    /// App、文件或文件夹。
    case open(String)
    case script(String)
    case nothing
}

public struct Binding: Codable, Hashable, Identifiable {
    public var id = UUID()
    public var trigger: Trigger
    public var action: Action
    public init(trigger: Trigger, action: Action) { self.trigger = trigger; self.action = action }
}

public struct ScrollPrefs: Codable, Equatable {
    public var smoothVertical = true, smoothHorizontal = true
    public var reverseVertical = true, reverseHorizontal = true
    /// 带上触控板的手势阶段：能回弹、能侧滑返回。
    public var trackpad = true
    public var feel = ScrollFeel()
    /// 按住时：加速 / 竖变横 / 暂停平滑。
    public var boost: Key?, sideways: Key?, precise: Key?
    public init() {}
}

/// 某个应用单独的滚轮手感。有这条就完全用它的，与通用设置互不牵连；删掉就回到通用。
public struct AppRule: Codable, Equatable, Identifiable {
    public var bundleID: String
    public var name: String
    public var scroll: ScrollPrefs
    public var id: String { bundleID }
    public init(bundleID: String, name: String, scroll: ScrollPrefs) { self.bundleID = bundleID; self.name = name; self.scroll = scroll }
}

public struct Prefs: Codable, Equatable {
    public var scroll = ScrollPrefs()
    public var bindings: [Binding] = []
    public var apps: [AppRule] = []
    public init() {}

    public func scroll(for app: String?) -> ScrollPrefs { apps.first { $0.bundleID == app }?.scroll ?? scroll }
}

/// 设置文件：改动即写；文件坏了就另存一份再用默认值，不悄悄丢数据。
public final class PrefsStore {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> Prefs {
        guard let data = try? Data(contentsOf: url) else { return Prefs() }
        do { return try JSONDecoder().decode(Prefs.self, from: data) } catch {
            let aside = url.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            return Prefs()
        }
    }

    public func save(_ p: Prefs) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(p).write(to: url, options: .atomic)
    }
}
