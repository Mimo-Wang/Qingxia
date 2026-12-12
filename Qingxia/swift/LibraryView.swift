import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct LibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store: GameStore
    @ObservedObject private var library: SGFLibrary
    @State private var query = ""
    @State private var importing = false
    @State private var name = ""
    @State private var naming: Naming?
    @State private var deleting: LibraryEntry?

    private enum Naming {
        case create, saveAs, rename(URL)
        var title: String {
            switch self {
            case .create: return "新建棋谱"
            case .saveAs: return "当前棋谱另存为"
            case .rename: return "重命名"
            }
        }
    }

    private let sidebar: Bool

    init(store: GameStore, sidebar: Bool = false) {
        self.sidebar = sidebar
        self.store = store
        library = store.library
    }

    private var matches: [LibraryEntry] {
        library.entries.filter {
            query.isEmpty || $0.name.localizedStandardContains(query) || $0.detail.localizedStandardContains(query)
        }
    }

    var body: some View {
        if sidebar {
            list
        } else {
            NavigationStack {
                list.searchable(text: $query, prompt: "文件名、标题或棋手").navigationTitle("棋谱库").toolbar { Button("完成") { dismiss() } }
            }
        }
    }

    private func closeSheet() {
        if !sidebar { dismiss() }
    }

    private var list: some View {
        List {
            if sidebar {
                TextField("搜索棋谱或棋手", text: $query).textFieldStyle(.roundedBorder)
            }
            if let issue = library.issue {
                Text(issue).foregroundStyle(.red).textSelection(.enabled)
            }
            Section {
                Button("新建棋谱", systemImage: "plus") { name = ""; naming = .create }
                Button("导入 SGF", systemImage: "square.and.arrow.down") { importing = true }
                Button("当前棋谱另存为", systemImage: "doc.badge.plus") {
                    name = store.tree.title
                    naming = .saveAs
                }
            } footer: {
                Text("导入的外部文件会复制到本机 SGF 文件夹。编辑后自动保存，同名文件保留两份。")
            }
            Section("本机 · \(matches.count) 份棋谱") {
                if matches.isEmpty {
                    Text(query.isEmpty ? "还没有棋谱" : "没有匹配的棋谱").foregroundStyle(.secondary)
                }
                ForEach(matches) { entry in row(entry) }
            }
        }

        .onAppear { library.flush(); refresh() }
        .refreshable { refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [SGF.type], allowsMultipleSelection: true) {
            importFiles($0)
        }
        .alert(naming?.title ?? "", isPresented: presented($naming), presenting: naming) { action in
            TextField("棋谱名", text: $name)
            Button("确定") { save(action) }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) {}
        }
        .alert("删除棋谱？", isPresented: presented($deleting), presenting: deleting) { entry in
            Button("删除", role: .destructive) { perform { try library.delete(entry.url) } }
            Button("取消", role: .cancel) {}
        } message: { entry in
            Text("将永久删除“\(entry.name)”。若为当前棋谱，棋盘会保留，继续编辑时另存新文件。")
        }
    }

    private func presented<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    private func row(_ entry: LibraryEntry) -> some View {
        HStack {
            Button {
                do {
                    store.load(try library.open(entry.url))
                    closeSheet()
                } catch { library.issue = error.localizedDescription }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        if library.currentURL == entry.url { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                        Text(entry.name).font(.headline)
                    }
                    Text(entry.detail).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
                    Text(entry.modified, format: .dateTime.year().month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            ShareLink(item: entry.url) { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(.borderless).accessibilityLabel("分享导出 \(entry.name)")
                .disabled(library.hasPendingChanges && library.currentURL == entry.url)
            Menu {
                Button("重命名", systemImage: "pencil") { name = entry.name; naming = .rename(entry.url) }
                Button("复制", systemImage: "doc.on.doc") { perform { try library.duplicate(entry.url) } }
                Button("删除", systemImage: "trash", role: .destructive) { deleting = entry }
            } label: { Image(systemName: "ellipsis.circle").padding(8) }
            .accessibilityLabel("管理 \(entry.name)")
        }
    }

    private func refresh() {
        do { try library.refresh() } catch { library.issue = error.localizedDescription }
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation(); query = ""; refresh() }
        catch { library.issue = error.localizedDescription }
    }

    private func save(_ action: Naming) {
        perform {
            switch action {
            case .create:
                guard library.flush() else { return }
                let old = store.tree
                let tree = GameTree(size: old.size, komi: old.komi, rules: old.rules)
                tree.title = name
                try library.saveAs(tree, name: name)
                store.load(tree)
                closeSheet()
            case .saveAs:
                try library.saveAs(store.tree, name: name)
            case .rename(let url):
                try library.rename(url, to: name)
            }
        }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            var errors: [String] = []
            var last: GameTree?
            for url in urls {
                do { last = try library.importFile(url) }
                catch { errors.append("\(url.lastPathComponent)：\(error.localizedDescription)") }
            }
            if let last { store.load(last); query = "" }
            if !errors.isEmpty { library.issue = errors.joined(separator: "\n") }
            refresh()
            if last != nil && urls.count == 1 { closeSheet() }
        } catch { library.issue = error.localizedDescription }
    }
}

private struct LibraryEvents: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let store: GameStore
    @ObservedObject var library: SGFLibrary

    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, next in if next != .active { library.flush() } }
            .onOpenURL { url in
                do { store.load(try library.importFile(url)) }
                catch { library.issue = "导入失败：\(error.localizedDescription)" }
            }
            .safeAreaInset(edge: .bottom) {
                if let issue = library.issue {
                    HStack {
                        Text(issue).font(.callout).foregroundStyle(.red)
                        Button("关闭") { library.issue = nil }
                    }.padding().background(.regularMaterial)
                }
            }
    }
}

extension View {
    @MainActor func libraryEvents(store: GameStore) -> some View {
        modifier(LibraryEvents(store: store, library: store.library))
    }
}
