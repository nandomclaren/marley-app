import SwiftUI
import MarleyCore

@main
struct MarleyApp: App {
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .tint(.marleyAccent)
                .overlay { LockCover(scenePhase: scenePhase) }
                .task { await store.syncNow() }
                .task { await AppLock.shared.unlock() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                store.refreshDay()
                CaptureCenter.shared.reload()
                store.publishWidgets()
                Task { await AppLock.shared.unlock() }
                if store.launchedOnce { Task { await store.syncNow() } }
            case .background:
                store.flushPendingPush()
                AppLock.shared.appWentToBackground()
            default: break
            }
            if phase == .active { store.launchedOnce = true }
        }
    }
}
