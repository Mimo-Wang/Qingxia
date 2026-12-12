import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: GameStore
    @ObservedObject private var models = ModelManager.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("board.coordinates") private var coordinates = true
    @AppStorage("board.numbers") private var numbers = false
    @AppStorage("board.candidates") private var hints = true
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("棋盘") {
                    Toggle("复盘模式 · 再次点按确认落子", isOn: $store.reviewMode)
                    Toggle("坐标", isOn: $coordinates)
                    Toggle("显示手数", isOn: $numbers)
                    Toggle("显示候选手", isOn: $hints)
                    Picker("热图", selection: $store.heatmap) {
                        ForEach(HeatmapMode.allCases) { Text($0.label).tag($0) }
                    }
                }
                Section("分析") {
                    Toggle("实时分析", isOn: $store.liveAnalysis)
                    Stepper("每手访问 \(store.visitsPerMove)", value: $store.visitsPerMove, in: 50...5000, step: 50)
                    Stepper("变化图 \(store.pvLength) 手", value: $store.pvLength, in: 1...50)
                    Stepper(value: $store.reportInterval, in: 0.1...3, step: 0.1) {
                        Text("报告间隔 \(store.reportInterval, specifier: "%.1f") 秒")
                    }
                }
                Section("恶手阈值") {
                    Stepper(value: $store.blunderThreshold, in: 0.5...30, step: 0.5) {
                        Text("损失 \(store.blunderThreshold, specifier: "%.1f") 目")
                    }
                    Stepper(value: $store.winrateThreshold, in: 1...100) {
                        Text("胜率下降 \(store.winrateThreshold, specifier: "%.0f") 个百分点")
                    }
                }
                modelSection
                Section {
                    NavigationLink("诊断与日志") { DiagnosticsView(store: store) }
                }
            }
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                switch result {
                case .success(let url): models.importModel(from: url)
                case .failure(let error): importError = error.localizedDescription
                }
            }
        }
    }

    private var modelSection: some View {
        Section {
            LabeledContent("模型", value: models.modelURL?.lastPathComponent ?? "待安装")
            Text(models.status).font(.subheadline)
            if models.isBusy {
                if let progress = models.progress { ProgressView(value: progress) }
                else { ProgressView() }
                Button("取消") { models.cancel() }
            } else {
                Button("下载默认模型") { importError = nil; models.download() }
                Button("从文件导入模型…") { importError = nil; importing = true }
            }
            if let error = importError ?? models.errorMessage {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
        } header: { Text("KataGo · Eigen CPU") } footer: {
            Text("仅支持 b10c128 的 .txt.gz 模型。请保留压缩格式，校验通过后自动加载。")
        }
    }
}

struct NewGameView: View {
    @ObservedObject var store: GameStore
    @Environment(\.dismiss) private var dismiss
    @State private var size = 19
    @State private var komi = 7.5
    @State private var rules = "chinese"
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("棋谱名（可选）", text: $name)
                Picker("棋盘", selection: $size) {
                    ForEach([9, 13, 19], id: \.self) { Text("\($0) 路").tag($0) }
                }.pickerStyle(.segmented)
                Picker("规则", selection: $rules) {
                    Text("中国规则").tag("chinese")
                    Text("日本规则").tag("japanese")
                }
                Stepper(value: $komi, in: -30...30, step: 0.5) { Text("贴目 \(komi, specifier: "%.1f")") }
            }
            .navigationTitle("新建棋谱").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        let tree = GameTree(size: size, komi: komi, rules: rules)
                        tree.title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.newGame(tree)
                        dismiss()
                    }
                }
            }
        }
    }
}
