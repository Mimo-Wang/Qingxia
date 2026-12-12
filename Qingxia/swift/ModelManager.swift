import Foundation
import Combine
import CryptoKit

private final class ModelProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let update: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?
    init(update: @escaping @Sendable (Double) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted, options: [.new]) { [update] value, _ in
            update(min(1, max(0, value.fractionCompleted)))
        }
    }
}

private enum ModelFile {
    static let name = "kata1-b10c128-s1141046784-d204142634.txt.gz"
    static let remote = URL(string: "https://media.katagotraining.org/uploaded/networks/models/kata1/" + name)!
    static let digest = "3d8a24697ba25fe4da39af4c2b6bd405907b0ad8295322f5a550fa2d8fe4a2f4"
    static let destination = URL.applicationSupportDirectory.appending(path: "Qingxia/model.txt.gz")

    static func verified(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, info.fileSize == 14_466_254 else {
            throw error("文件大小不符，请选择完整的 \(name)")
        }
        let data = try Data(contentsOf: url)
        guard data.starts(with: [0x1f, 0x8b]),
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else {
            throw error("模型 SHA-256 校验失败，请重新下载 \(name)")
        }
        return data
    }

    static func error(_ message: String) -> NSError {
        NSError(domain: "Qingxia.Model", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func install(_ url: URL) throws {
        let bytes = try verified(url)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: destination, options: .atomic)
        var target = destination
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }
}

@MainActor final class ModelManager: ObservableObject {
    static let shared = ModelManager()
    @Published private(set) var modelURL: URL?
    @Published private(set) var isBusy = false
    @Published private(set) var status = "尚未检查模型"
    @Published private(set) var errorMessage: String?
    @Published private(set) var progress: Double?
    private var job: Task<Void, Never>?
    private var generation = UUID()
    private init() {}

    func refresh() { run(checkCache: true) }
    func download() { run() }
    func importModel(from url: URL) { run(source: url) }
    func cancel() { job?.cancel() }

    private func run(checkCache: Bool = false, source: URL? = nil) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        status = source != nil ? "正在校验导入文件" : (checkCache ? "正在检查模型缓存" : "正在下载模型")
        let id = UUID()
        generation = id
        let delegate = ModelProgress { value in
            Task { @MainActor in
                let manager = ModelManager.shared
                if manager.generation == id && manager.isBusy { manager.progress = value }
            }
        }
        job = Task {
            defer { isBusy = false; progress = nil; job = nil }
            do {
                try await Self.prepare(checkCache: checkCache, source: source, delegate: delegate)
                status = "b10c128 已校验"
                modelURL = ModelFile.destination
            } catch {
                if Task.isCancelled { status = "已取消" }
                else {
                    status = "模型准备失败"
                    errorMessage = error.localizedDescription
                    BootLog.write("模型准备失败 \(error.localizedDescription)")
                }
            }
        }
    }

    private nonisolated static func prepare(checkCache: Bool, source: URL?, delegate: ModelProgress) async throws {
        if let source {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            guard source.lastPathComponent.lowercased().hasSuffix(".txt.gz") else {
                throw ModelFile.error("仅支持 \(ModelFile.name)")
            }
            try ModelFile.install(source)
            return
        }
        if checkCache {
            if (try? ModelFile.verified(ModelFile.destination)) != nil { return }
            if let url = Bundle.main.url(forResource: "model", withExtension: "txt.gz"),
               (try? ModelFile.install(url)) != nil { return }
        }
        try Task.checkCancellation()
        await MainActor.run { shared.status = "正在下载 b10c128（约 14 MB）"; shared.progress = 0 }
        var request = URLRequest(url: ModelFile.remote, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (tmp, response) = try await URLSession.shared.download(for: request, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ModelFile.error("下载失败 HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        try ModelFile.install(tmp)
    }
}
