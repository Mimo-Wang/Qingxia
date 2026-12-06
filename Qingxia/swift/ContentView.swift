import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var store: GameStore
    @State private var showExporter = false
    @State private var sgfDocument = SGFDocument(text: "")

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            VStack(spacing: 8) {
                BoardView(store: store)
                    .padding(.horizontal)

                HStack {
                    Text("第 \(store.currentTurn) 手 · \(store.nextColor == .black ? "黑" : "白")先行")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("点击交叉点落子，点击候选手看 PV")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)

                HStack(spacing: 8) {
                    Button("虚手") { store.pass() }
                    Button("悔棋") { store.undo() }
                    Button("重开") { store.resetGame() }
                    Button("整盘分析") { store.analyzeAll() }
                    Button(store.heatmap.label) { cycleHeatmap() }
                }
                .buttonStyle(.bordered)
                .font(.caption)
                .padding(.horizontal)
            }
            .navigationTitle("Qingxia")
        } detail: {
            VStack(spacing: 0) {
                CandidateListView(store: store)
                Divider()
                AnalysisPanel(store: store)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.showSGFImporter = true
                } label: {
                    Label("导入 SGF", systemImage: "square.and.arrow.down")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    sgfDocument = SGFDocument(text: store.exportSGF())
                    showExporter = true
                } label: {
                    Label("导出 SGF", systemImage: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.showSettings = true
                } label: {
                    Label("设置", systemImage: "gearshape")
                }
            }
        }
        .sheet(isPresented: $store.showSettings) {
            SettingsView(store: store)
        }
        .fileImporter(
            isPresented: $store.showSGFImporter,
            allowedContentTypes: [SGF.type],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { store.importSGF(at: url) }
            case .failure(let error):
                store.setError("SGF 导入失败：\(error.localizedDescription)")
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: sgfDocument,
            contentType: SGF.type,
            defaultFilename: "katago-game.sgf"
        ) { _ in }
        .task {
            store.bootstrap()
        }
    }

    private func cycleHeatmap() {
        switch store.heatmap {
        case .none: store.heatmap = .ownership
        case .ownership: store.heatmap = .policy
        case .policy: store.heatmap = .none
        }
    }
}

// MARK: - SGF 文档封装

struct SGFDocument: FileDocument {
    static var readableContentTypes: [UTType] { [SGF.type] }

    var text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: text.data(using: .utf8) ?? Data())
    }
}
