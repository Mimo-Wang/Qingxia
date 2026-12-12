import Foundation

@main
struct LibraryTests {
    @MainActor static func main() async throws {
        let files = FileManager.default
        let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temp) }
        let library = SGFLibrary(directory: temp.appendingPathComponent("SGF", isDirectory: true))
        let source = temp.appendingPathComponent("测试.SGF")
        let original = Data("\u{feff}(;GM[1]SZ[19]PB[青]PW[夏];B[aa](;W[bc])(;W[cd]))".utf8)
        try original.write(to: source)
        let game = try library.importFile(source)
        let first = library.currentURL!
        precondition(first != source)
        game.root.comment = "自动保存"
        library.autosave(game)
        let secondGame = try library.importFile(source)
        let second = library.currentURL!
        precondition(first != second)
        let preserved = try Data(contentsOf: source)
        precondition(preserved == original)
        let saved = try SGF.parse(String(contentsOf: first, encoding: .utf8))
        precondition(saved.root.comment == "自动保存" && saved.root.children.first?.children.count == 2)
        try library.rename(second, to: "测试")
        let renamed = library.currentURL!
        precondition(renamed != first && renamed != second)
        try library.duplicate(renamed)
        try library.refresh()
        precondition(library.entries.count == 3 && library.entries.allSatisfy { $0.detail.contains("青") })
        do { try library.saveAs(game, name: "../越界"); fatalError("路径越界") } catch {}
        do { try library.delete(source); fatalError("删除了外部文件") } catch {}
        let invalid = temp.appendingPathComponent("bad.sgf")
        try Data("not sgf".utf8).write(to: invalid)
        do { _ = try library.importFile(invalid); fatalError("接受无效棋谱") } catch {}
        precondition(library.currentURL == renamed)
        library.autosave(secondGame)
        try original.dropFirst(3).write(to: renamed)
        precondition(!library.detach() && library.issue != nil)
        try library.saveAs(secondGame, name: "恢复")
        let recovery = library.currentURL!
        library.autosave(secondGame)
        try library.delete(recovery)
        try await Task.sleep(nanoseconds: 700_000_000)
        precondition(!files.fileExists(atPath: recovery.path) && library.currentURL == nil)
        library.autosave(GameTree())
        try await Task.sleep(nanoseconds: 800_000_000)
        precondition(library.currentURL != nil && library.detach())
        print("LibraryTests passed")
    }
}
