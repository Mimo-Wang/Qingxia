import SwiftUI

@main
@MainActor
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
                .libraryEvents(store: store)
                .task { store.bootstrap() }
        }
    }
}
