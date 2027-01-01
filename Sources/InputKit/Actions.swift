import AppKit
import CoreGraphics

/// 本软件自己发出的事件都带这个记号，避免再次处理自己。
let ownMark: Int64 = 0x4734_3953_45

public enum Performer {
    static let source = CGEventSource(stateID: .privateState)
    private static let work = DispatchQueue(label: "G49SE.actions", qos: .userInitiated)

    private static func post(_ e: CGEvent?) {
        e?.setIntegerValueField(.eventSourceUserData, value: ownMark)
        e?.post(tap: .cghidEventTap)
    }

    static func key(_ code: UInt16, _ mods: Mods, down: Bool) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        var f = mods.flags
        // 方向键与功能键在真键盘上自带这两个标记，缺了系统快捷键不认。
        if (123...126).contains(code) { f.insert(.maskNumericPad); f.insert(.maskSecondaryFn) }
        e?.flags = f
        post(e)
    }

    private static func media(_ m: MediaAction) {
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            post(NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                    timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                    data1: m.rawValue << 16 | state << 8, data2: -1)?.cgEvent)
        }
    }

    /// 动作没做成时回报原因，由界面显示。
    public static var onFailure: ((String) -> Void)?

    private static func run(_ tool: String, _ args: [String], name: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.terminationHandler = { if $0.terminationStatus != 0 { onFailure?("「\(name)」没成功（返回 \($0.terminationStatus)）") } }
        do { try p.run() } catch { onFailure?("「\(name)」没能启动：\(error.localizedDescription)") }
    }

    private static func exists(_ path: String) -> Bool {
        if FileManager.default.fileExists(atPath: path) { return true }
        onFailure?("找不到「\((path as NSString).lastPathComponent)」，可能被移走了。请重新选一次")
        return false
    }

    private static func system(_ a: SystemAction) {
        let mission = "/System/Applications/Mission Control.app"
        switch a {
        case .missionControl: run("/usr/bin/open", [mission], name: "调度中心")
        case .showDesktop: run("/usr/bin/open", [mission, "--args", "1"], name: "显示桌面")
        case .appWindows: run("/usr/bin/open", [mission, "--args", "2"], name: "当前应用的窗口")
        case .launcher:
            let apps = ["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"]
            if let p = apps.first(where: FileManager.default.fileExists(atPath:)) { run("/usr/bin/open", [p], name: "全部应用") } else { onFailure?("这个系统里没有「全部应用」") }
        case .lockScreen: key(12, [.control, .command], down: true); key(12, [.control, .command], down: false)
        case .sleepDisplay: run("/usr/bin/pmset", ["displaysleepnow"], name: "关闭显示器")
        }
    }

    /// 脚本有执行位就直接运行，否则交给 zsh。
    private static func script(_ path: String) {
        guard exists(path) else { return }
        let name = (path as NSString).lastPathComponent
        if FileManager.default.isExecutableFile(atPath: path) { run(path, [], name: name) } else { run("/bin/zsh", [path], name: name) }
    }

    /// 按下与松开都会进来；快捷键跟手按住，其余只在按下时执行一次。鼠标键与滚动由 InputTap 处理。
    static func perform(_ a: Action, down: Bool) {
        if case let .shortcut(code, mods) = a { key(code, mods, down: down); return }
        guard down else { return }
        work.async {
            switch a {
            case .system(let s): system(s)
            case .media(let m): media(m)
            case .open(let p): if exists(p) { run("/usr/bin/open", [p], name: (p as NSString).lastPathComponent) }
            case .script(let p): script(p)
            case .shortcut, .mouse, .scroll, .dpi, .nothing: break
            }
        }
    }
}
