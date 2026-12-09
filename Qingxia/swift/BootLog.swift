import Foundation

/// 启动日志：写入 App 的 Documents 目录（可通过「文件」App 访问）。
/// 每次写入后立刻 synchronize + UserDefaults 双写，即使进程被系统强杀
/// （fatalError / SIGABRT / OOM）也能保留最后一步，供下次启动或崩溃日志定位。
enum BootLog {
    private enum Key {
        static let current = "qingxia_boot_stage_current"
        static let previous = "qingxia_boot_stage_previous"
    }

    /// 上一次运行结束时的最后阶段；若为 nil 或含 "完成" 则视为正常。
    static var previousStage: String? {
        UserDefaults.standard.string(forKey: Key.previous)
    }

    /// 上次是否异常终止（最后阶段不是"bootstrap 完成"）。
    static var lastRunCrashed: Bool {
        guard let prev = previousStage else { return false }
        return !prev.contains("完成")
    }

    static let url: URL = {
        let fm = FileManager.default
        // Documents 是 iOS 上唯一可被「文件」App 读取的目录（需开启 File Sharing）。
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("qingxia_boot.log")
    }()

    static func write(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = FileHandle(forWritingAtPath: url.path) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.synchronize()
            try? handle.close()
        } else {
            try? data.write(to: url, options: .atomic)
        }
        UserDefaults.standard.set(message, forKey: Key.current)
    }

    /// 读取启动日志全文（供屏幕诊断显示，不依赖「文件」App）。
    static func read() -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? "(尚无启动日志)"
    }

    /// 读取 C++ 早期探针日志（dyld 阶段 + 致命信号）。
    static func readProbe() -> String {
        let probeURL = url.deletingLastPathComponent().appendingPathComponent("qingxia_probe.log")
        return (try? String(contentsOf: probeURL, encoding: .utf8)) ?? "(尚无早期探针日志——说明 Mach-O 未加载成功)"
    }

    /// 每次冷启动调用：把上一次的阶段归档到 previous，再开始新的一轮。
    static func reset() {
        if let current = UserDefaults.standard.string(forKey: Key.current) {
            UserDefaults.standard.set(current, forKey: Key.previous)
        }
        write("=== Qingxia 新启动 ===")
    }
}
