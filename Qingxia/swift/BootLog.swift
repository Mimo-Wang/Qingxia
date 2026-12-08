import Foundation

/// 极简启动日志：写入 App 的 Application Support / qingxia_boot.log。
/// 目的：侧载后若闪退，用户可直接从「文件」App 查看走到哪一步，
/// 无需 Mac 或崩溃日志即可定位启动阶段问题。
enum BootLog {
    static let url: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("qingxia_boot.log")
    }()

    static func write(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = FileHandle(forWritingAtPath: url.path) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    static func reset() {
        try? FileManager.default.removeItem(at: url)
        write("=== Qingxia 启动 ===")
    }
}
