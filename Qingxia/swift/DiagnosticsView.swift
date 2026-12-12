import SwiftUI

struct DiagnosticsView: View {
    @ObservedObject var store: GameStore
    @State private var probe = ""
    @State private var boot = ""

    var body: some View {
        List {
            Section("KataGo") {
                Text(store.statusText)
                if let error = store.engineError {
                    Text(error).foregroundStyle(.red).textSelection(.enabled)
                }
                if !store.isEngineReady && !store.engineStarting {
                    Button("重试启动") { store.retryEngine() }
                }
                if let stage = BootLog.previousStage {
                    LabeledContent("上次记录", value: stage)
                }
            }
            log("引擎 · 最近 100 行", store.logs.suffix(100).joined(separator: "\n"))
            log("启动日志", boot)
            log("早期探针", probe)
        }
        .navigationTitle("诊断与日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("刷新") { refresh() } }
        .onAppear { refresh() }
    }

    private func log(_ title: String, _ text: String) -> some View {
        Section(title) {
            Text(text.isEmpty ? "暂无记录" : text)
                .font(.caption.monospaced()).textSelection(.enabled)
        }
    }

    private func refresh() {
        boot = String(BootLog.read().suffix(12_000))
        probe = String(BootLog.readProbe().suffix(6_000))
    }
}
