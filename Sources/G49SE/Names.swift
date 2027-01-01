import AppKit
import InputKit

/// 键位的 Mac 键码、HID 键码与显示名。一张表管三处：录制、写进鼠标、界面文字。
enum KeyNames {
    private static let table: [(UInt16, String)] = [
        (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"), (5, "G"), (4, "H"), (34, "I"), (38, "J"), (40, "K"), (37, "L"), (46, "M"),
        (45, "N"), (31, "O"), (35, "P"), (12, "Q"), (15, "R"), (1, "S"), (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"), (16, "Y"), (6, "Z"),
        (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"), (29, "0"),
        (36, "↩"), (53, "⎋"), (51, "⌫"), (48, "⇥"), (49, "空格"), (27, "-"), (24, "="), (33, "["), (30, "]"), (42, "\\"), (41, ";"), (39, "'"),
        (50, "`"), (43, ","), (47, "."), (44, "/"), (122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"), (96, "F5"), (97, "F6"), (98, "F7"),
        (100, "F8"), (101, "F9"), (109, "F10"), (103, "F11"), (111, "F12"), (105, "F13"), (107, "F14"), (113, "F15"), (106, "F16"), (64, "F17"),
        (79, "F18"), (80, "F19"), (90, "F20"), (115, "↖"), (119, "↘"), (116, "⇞"), (121, "⇟"), (117, "⌦"), (123, "←"), (124, "→"), (125, "↓"), (126, "↑"),
        (76, "⌅"), (114, "帮助"), (71, "清除"),
    ]
    private static let names = Dictionary(uniqueKeysWithValues: table)
    static func name(_ code: UInt16) -> String { names[code] ?? "键 \(code)" }
}

extension Mods {
    var symbols: String { [(Mods.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { contains($0.0) }.map(\.1).joined() }
}

extension Key {
    var name: String {
        switch self {
        case .button(0): "左键"
        case .button(1): "右键"
        case .button(2): "中键"
        case .button(3): "后退键"
        case .button(4): "前进键"
        case .dpi: "DPI 键"
        case .button(let n): "鼠标键 \(n + 1)"
        case .keyboard(let c): KeyNames.name(c)
        case .modifier(let m): m.symbols
        }
    }
}

extension Trigger { var name: String { (mods.isEmpty ? "" : mods.symbols + " ") + key.name } }

extension Action {
    var name: String {
        switch self {
        case .shortcut(let k, let m): Library.name(of: self) ?? (m.symbols + KeyNames.name(k))
        case .mouse(0): "左键点击"
        case .mouse(1): "右键点击"
        case .mouse(2): "中键点击"
        case .mouse(3): "鼠标后退键"
        case .mouse(4): "鼠标前进键"
        case .mouse(let n): "鼠标键 \(n + 1)"
        case .scroll(let d): ["up": "向上滚", "down": "向下滚", "left": "向左滚", "right": "向右滚"][d.rawValue]!
        case .system(let s):
            switch s {
            case .missionControl: "调度中心"
            case .appWindows: "当前应用的窗口"
            case .showDesktop: "显示桌面"
            case .launcher: "全部应用"
            case .lockScreen: "锁定屏幕"
            case .sleepDisplay: "关闭显示器"
            }
        case .media(let m):
            switch m {
            case .volumeUp: "调高音量"
            case .volumeDown: "调低音量"
            case .mute: "静音"
            case .brightnessUp: "调亮屏幕"
            case .brightnessDown: "调暗屏幕"
            case .playPause: "播放 / 暂停"
            case .next: "下一首"
            case .previous: "上一首"
            }
        case .open(let p): "打开 " + FileManager.default.displayName(atPath: p)
        case .script(let p): "运行 " + (p as NSString).lastPathComponent
        case .dpi(let d): ["", "DPI 升一档", "DPI 降一档", "换 DPI 档"][Int(d.rawValue)]
        case .nothing: "停用"
        }
    }
}

/// 现成动作。快捷键类就是标准的系统默认键位，没有别的魔法。
enum Library {
    struct Group: Identifiable { let title: String; let items: [(String, Action)]; var id: String { title } }
    private static func k(_ name: String, _ code: UInt16, _ m: Mods) -> (String, Action) { (name, .shortcut(key: code, mods: m)) }
    private static func plain(_ a: [Action]) -> [(String, Action)] { a.map { ($0.name, $0) } }

    private static let shortcuts: [Group] = [
        Group(title: "窗口与标签", items: [k("关闭窗口", 13, .command), k("关闭全部窗口", 13, [.command, .option]), k("最小化", 46, .command), k("隐藏应用", 4, .command),
            k("隐藏其他应用", 4, [.command, .option]), k("全屏", 3, [.command, .control]), k("新标签页", 17, .command), k("恢复标签页", 17, [.command, .shift]),
            k("上一个标签页", 48, [.control, .shift]), k("下一个标签页", 48, .control), k("退出应用", 12, .command), k("强制退出…", 53, [.command, .option])]),
        Group(title: "切换", items: [k("左边的桌面", 123, .control), k("右边的桌面", 124, .control), k("切换应用", 48, .command), k("切换同应用窗口", 50, .command), k("聚焦搜索", 49, .command)]),
        Group(title: "编辑", items: [k("拷贝", 8, .command), k("粘贴", 9, .command), k("剪切", 7, .command), k("全选", 0, .command), k("撤销", 6, .command), k("重做", 6, [.command, .shift]),
            k("存储", 1, .command), k("查找", 3, .command), k("打印", 35, .command), k("粗体", 11, .command), k("斜体", 34, .command), k("表情与符号", 49, [.control, .command])]),
        Group(title: "导航", items: [k("后退 ⌘[", 33, .command), k("前进 ⌘]", 30, .command), k("刷新", 15, .command), k("放大", 24, .command), k("缩小", 27, .command), k("实际大小", 29, .command),
            k("上翻一页", 116, []), k("下翻一页", 121, []), k("到顶部", 126, .command), k("到底部", 125, .command), k("退出键", 53, [])]),
        Group(title: "截图", items: [k("截全屏", 20, [.command, .shift]), k("截选区", 21, [.command, .shift]), k("选区拷贝到剪贴板", 21, [.command, .shift, .control]), k("截图面板", 23, [.command, .shift])]),
        Group(title: "访达", items: [k("新建窗口", 45, .command), k("新建文件夹", 45, [.command, .shift]), k("显示简介", 34, [.command, .option]), k("制作副本", 2, .command), k("前往文件夹…", 5, [.command, .shift]),
            k("移到废纸篓", 51, .command), k("显示隐藏文件", 47, [.command, .shift])]),
    ]
    static let groups: [Group] = [
        Group(title: "鼠标", items: plain([.mouse(3), .mouse(4), .mouse(2), .mouse(0), .mouse(1)] + ScrollDirection.allCases.map(Action.scroll))),
        Group(title: "DPI", items: plain([.dpi(.loop), .dpi(.up), .dpi(.down)])),
        Group(title: "系统", items: plain(SystemAction.allCases.map(Action.system))),
        Group(title: "媒体", items: plain([.playPause, .next, .previous, .volumeUp, .volumeDown, .mute, .brightnessUp, .brightnessDown].map(Action.media))),
    ] + shortcuts

    private static let byAction = Dictionary(shortcuts.flatMap(\.items).map { ($0.1, $0.0) }, uniquingKeysWith: { a, _ in a })
    static func name(of a: Action) -> String? { byAction[a] }
}
