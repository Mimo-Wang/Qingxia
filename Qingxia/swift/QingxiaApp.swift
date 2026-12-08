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
            ContentView()
                .environmentObject(store)
                .task {
                    BootLog.write("ContentView 出现")
                }
        }
    }
}
