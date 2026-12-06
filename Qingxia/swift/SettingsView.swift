import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: GameStore

    var body: some View {
        NavigationStack {
            Form {
                Section("棋盘") {
                    Picker("路数", selection: $store.boardSize) {
                        Text("9 路").tag(9)
                        Text("13 路").tag(13)
                        Text("19 路").tag(19)
                    }
                    .pickerStyle(.segmented)

                    Stepper(value: $store.komi, in: 0...30, step: 0.5) {
                        Text("贴目 \(store.komi, specifier: "%.1f")")
                    }

                    Picker("规则", selection: $store.rules) {
                        Text("中国规则").tag("chinese")
                        Text("日本规则").tag("japanese")
                    }
                }

                Section("引擎") {
                    VStack(alignment: .leading) {
                        Text("每手访问数 \(store.visitsPerMove)")
                        Slider(value: Binding(
                            get: { Double(store.visitsPerMove) },
                            set: { store.visitsPerMove = Int($0) }
                        ), in: 50...1600, step: 50)
                    }

                    Picker("热图", selection: $store.heatmap) {
                        ForEach(HeatmapMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Button("整盘自动分析") { store.analyzeAll() }
                }

                Section("模型") {
                    LabeledContent("内置模型", value: "b18c384nbt (~98 MB)")
                    LabeledContent("后端", value: "Metal / MPSGraph（目标）")
                    Text("b28 / tf3 等大模型建议从「文件」App 导入后再切换，避免 IPA 过大。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("对局") {
                    Button("重新开始", role: .destructive) { store.resetGame() }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { store.showSettings = false }
                }
            }
        }
    }
}
