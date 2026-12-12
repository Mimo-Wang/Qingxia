import Foundation
import Combine

/// 文件即索引。无效的 SGF 仍可重命名、分享或删除，不阻断其他棋谱。
struct LibraryEntry: Identifiable {
    let url: URL
    let modified: Date
    let detail: String
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }

    init(url: URL, modified: Date, tree: GameTree?) {
        self.url = url
        self.modified = modified
        guard let tree else {
            detail = "无法解析，请检查 SGF 格式或编码"
            return
        }
        let players = [tree.blackName, tree.whiteName].filter { !$0.isEmpty }.joined(separator: " 对 ")
        detail = [tree.title, players, "\(tree.size) 路", "\(tree.mainLine.last?.depth ?? 0) 手"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private enum LibraryError: LocalizedError {
    case tooLarge
    case invalidName, invalidFile, encoding, conflict
    var errorDescription: String? {
        switch self {
        case .tooLarge: return "棋谱超过 8 MiB 限制。"
        case .invalidName: return "请输入有效的棋谱名，不能以点开头或包含斜线、冒号和控制字符。"
        case .invalidFile: return "请选择有效的 .sgf 文件。"
        case .encoding: return "无法读取文字，请转为 UTF-8 编码后导入。"
        case .conflict: return "原棋谱在外部被修改或移动。请用“另存为”保留当前编辑。"
        }
    }
}

@MainActor
final class SGFLibrary: ObservableObject {
    @Published private(set) var entries: [LibraryEntry] = []
    @Published private(set) var currentURL: URL?
    @Published var issue: String?
    let directory: URL
    private var baseline: Data?
    @Published private var pending: GameTree?
    var hasPendingChanges: Bool { pending != nil }
    private var debounce: Task<Void, Never>?
    private let files = FileManager.default

    init(directory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("SGF", isDirectory: true)) {
        self.directory = directory.standardizedFileURL
    }

    private func prepare() throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func destination(_ proposed: String) throws -> URL {
        try prepare()
        var name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".sgf") { name.removeLast(4) }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        guard !name.isEmpty, !name.hasPrefix("."), name.rangeOfCharacter(from: invalid) == nil else {
            throw LibraryError.invalidName
        }
        var suffix = 1
        while true {
            let stem = suffix == 1 ? name : "\(name) (\(suffix))"
            let url = directory.appendingPathComponent(stem + ".sgf", isDirectory: false)
            if !files.fileExists(atPath: url.path) { return url }
            suffix += 1
        }
    }

    private func validate(_ url: URL) throws {
        guard url.deletingLastPathComponent().standardizedFileURL.path == directory.path,
              url.pathExtension.lowercased() == "sgf",
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw LibraryError.invalidFile
        }
    }

    private func readData(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 8 * 1024 * 1024
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw LibraryError.tooLarge }
        return data
    }

    private func encoded(_ tree: GameTree) throws -> Data {
        let data = Data(SGF.encode(tree).utf8)
        guard data.count <= 8 * 1024 * 1024 else { throw LibraryError.tooLarge }
        return data
    }

    private func decode(_ data: Data) throws -> GameTree {
        guard var text = String(data: data, encoding: .utf8) else { throw LibraryError.encoding }
        if text.first == "\u{feff}" { text.removeFirst() }
        return try SGF.parse(text)
    }

    func refresh() throws {
        try prepare()
        let urls = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [
            .isRegularFileKey, .contentModificationDateKey
        ], options: .skipsHiddenFiles)
        entries = urls.compactMap { url -> LibraryEntry? in
            guard url.pathExtension.lowercased() == "sgf",
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  info.isRegularFile == true else { return nil }
            let tree = try? decode(readData(url))
            return LibraryEntry(url: url.standardizedFileURL, modified: info.contentModificationDate ?? .distantPast, tree: tree)
        }.sorted { $0.modified > $1.modified }
    }

    /// 在切换文档前同步落盘，失败时保留旧关联与待写棋树。
    private func commit() throws {
        debounce?.cancel()
        debounce = nil
        guard let tree = pending else { return }
        let data = try encoded(tree)
        let url: URL
        if let currentURL {
            url = currentURL
            guard (try? readData(url)) == baseline else { throw LibraryError.conflict }
        } else {
            url = try destination(tree.title.isEmpty ? "未命名棋谱" : tree.title)
        }
        try data.write(to: url, options: .atomic)
        attach(url, data: data, tree: tree)
    }

    private func attach(_ url: URL, data: Data, tree: GameTree) {
        entries.removeAll { $0.url == url }
        entries.insert(LibraryEntry(url: url, modified: Date(), tree: tree), at: 0)
        debounce?.cancel()
        debounce = nil
        pending = nil
        currentURL = url
        baseline = data
        issue = nil
    }

    func autosave(_ tree: GameTree) {
        pending = tree
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 450_000_000) } catch { return }
            self?.flush()
        }
    }

    @discardableResult
    func flush() -> Bool {
        do { try commit(); return true }
        catch { issue = "自动保存失败：\(error.localizedDescription)"; return false }
    }

    @discardableResult
    func detach() -> Bool {
        guard flush() else { return false }
        currentURL = nil
        baseline = nil
        return true
    }

    func saveAs(_ tree: GameTree, name: String) throws {
        let url = try destination(name)
        let data = try encoded(tree)
        try data.write(to: url, options: .atomic)
        attach(url, data: data, tree: tree)
    }

    func open(_ url: URL) throws -> GameTree {
        try commit()
        try validate(url)
        let data = try readData(url)
        let tree = try decode(data)
        attach(url, data: data, tree: tree)
        return tree
    }

    func importFile(_ source: URL) throws -> GameTree {
        guard source.isFileURL, source.pathExtension.lowercased() == "sgf" else { throw LibraryError.invalidFile }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        if source.deletingLastPathComponent().standardizedFileURL.path == directory.path {
            return try open(source.standardizedFileURL)
        }
        let data = try readData(source)
        let tree = try decode(data)
        try commit()
        let url = try destination(source.deletingPathExtension().lastPathComponent)
        try data.write(to: url, options: .withoutOverwriting)
        attach(url, data: data, tree: tree)
        return tree
    }

    func rename(_ source: URL, to name: String) throws {
        try commit()
        try validate(source)
        if source.deletingPathExtension().lastPathComponent == name { return }
        let target = try destination(name)
        try files.moveItem(at: source, to: target)
        if currentURL == source { currentURL = target }
    }

    func duplicate(_ source: URL) throws {
        try commit()
        try validate(source)
        let target = try destination(source.deletingPathExtension().lastPathComponent + " 副本")
        try files.copyItem(at: source, to: target)
    }

    func delete(_ source: URL) throws {
        try validate(source)
        try files.removeItem(at: source)
        if currentURL == source {
            debounce?.cancel()
            debounce = nil
            pending = nil
            currentURL = nil
            baseline = nil
        }
    }
}
