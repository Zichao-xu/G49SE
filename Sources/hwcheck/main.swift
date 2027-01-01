import Foundation
import MouseKit

// 真机检查：读 → 改第 5 档 → 回读 → 恢复 → 逐字节比对；`listen 秒数` 只监听按键与实测回报率。
setvbuf(stdout, nil, _IONBF, 0)
guard HIDService.permitted else { print("没有输入监控权限"); exit(2) }
let t0 = Date()
let svc = HIDService { e in print(String(format: "%6.2fs", Date().timeIntervalSince(t0)), e) }
svc.start()
let args = CommandLine.arguments
_ = Task {
    try await Task.sleep(nanoseconds: 400_000_000)
    do {
        let before = try await svc.run { try $0.load() }
        print("设置", before.settings, "电量", try await svc.run { try $0.battery() })
        if args.contains("write") {
            var s = before.settings; let i = s.active == 4 ? 3 : 4
            s.stages[i] = s.stages[i] == 5000 ? 4800 : 5000
            let want = s
            let a = Date(); let mid = try await svc.run { try $0.store(want) }
            print("写入后", mid.settings.stages, String(format: "%.2fs", Date().timeIntervalSince(a)))
            let end = try await svc.run { try $0.restore(before) }
            print("恢复后", end.settings.stages, "设置一致:", end.settings == before.settings, "逐字节一致:", end == before)
            print("差异字节", zip(before.config, end.config).enumerated().filter { $0.element.0 != $0.element.1 }.map { ($0.offset, $0.element.0, $0.element.1) })
        }
        if args.contains("lift") {   // 垫高模式 + 滤抖
            var s = before.settings; s.highLift = true; s.steady = true; let want = s
            let m = try await svc.run { try $0.store(want) }
            print("已打开，回读：垫高", m.settings.highLift, "滤抖", m.settings.steady)
        }
        if args.contains("factorykeys") { try await svc.run { try $0.storeKeys([:]) }; print("按键已写回出厂") }
        if let k = args.firstIndex(of: "restore") {
            let raw = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: args[k + 1])))
            func b(_ n: String, _ c: Int) -> [UInt8] { raw[n]!.split(separator: " ").prefix(c).map { UInt8($0, radix: 16)! } }
            let m = try Memory(config: b("config_000", 86))
            print("按备份恢复，逐字节一致:", try await svc.run { try $0.restore(m) } == m)
        }
        if let k = args.firstIndex(of: "listen") { try await Task.sleep(nanoseconds: UInt64(args[k + 1])! * 1_000_000_000) }
        exit(0)
    } catch { print("失败", error); exit(1) }
}
RunLoop.main.run()
