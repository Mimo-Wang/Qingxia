import SwiftUI

@main
struct QingxiaApp: App {
    @StateObject private var store = GameStore()

    init() {
        BootLog.reset()
        BootLog.write("App init 完成")
    }

    var body: some Scene {
        WindowGroup {
            DiagnosticsView()
                .environmentObject(store)
                .task {
                    BootLog.write("根视图出现（诊断屏）")
                }
        }
    }
}
