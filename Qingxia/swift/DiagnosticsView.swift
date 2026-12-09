import SwiftUI

/// 启动诊断屏：App 冷启动后首先显示，把「早期探针日志」和「启动日志」直接画在屏幕上，
/// 不依赖「文件」App（其 File Sharing 可能不可见）。用于定位「一进即闪退」发生在哪一层。
/// 只有用户点「启动引擎」后才进入引擎初始化；这样可区分：
///   - 进不来此屏 → 崩溃在 dyld / C++ 静态初始化 / 系统启动校验（看 qingxia_probe.log）
///   - 进得来但点按钮后崩 → 崩溃在 KataGo 引擎（屏幕日志会停在某一步）
struct DiagnosticsView: View {
    @EnvironmentObject var store: GameStore
    @State private var probeText = ""
    @State private var bootText = ""
    @State private var entered = false

    var body: some View {
        Group {
            if entered {
                ContentView()
            } else {
                diagnoseScreen
            }
        }
    }

    private var diagnoseScreen: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Qingxia 启动诊断").font(.title2.bold())
                        Text("若上一版一进就闪退，本屏可定位崩溃发生在哪一层。请把内容截图发给开发者。")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    logBox(title: "① 早期探针（Mach-O 加载 / 致命信号）", text: probeText, mono: true)
                    logBox(title: "② 启动日志（Swift 阶段）", text: bootText, mono: true)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("③ 手动测试引擎").font(.headline)
                        Text("点下方按钮才会初始化 KataGo。若点后立即闪退，说明崩溃在引擎加载模型阶段；屏幕日志会停在最后一步。")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button("启动 KataGo 引擎") {
                                store.bootstrap()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { refresh() }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("刷新日志") { refresh() }
                            .buttonStyle(.bordered)
                        }
                    }

                    Button("进入主界面（不启动引擎）") {
                        entered = true
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
            }
            .navigationTitle("诊断")
            .onAppear { refresh() }
        }
    }

    private func logBox(title: String, text: String, mono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ScrollView {
                Text(text)
                    .font(mono ? .caption2.monospaced() : .caption)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)
            .padding(10)
            .background(Color.black.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func refresh() {
        probeText = BootLog.readProbe()
        bootText = BootLog.read()
    }
}
