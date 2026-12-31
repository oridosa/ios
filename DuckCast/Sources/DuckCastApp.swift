import SwiftUI

@main
struct DuckCastApp: App {
    /// v0.3.12 — AirPlay 미러링·외부 디스플레이 씬(`ExternalDisplaySceneDelegate`)을 받기 위한 앱 대리자.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = RecentConnectionsStore()
    @StateObject private var session = DuckCastSession()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(session)
        }
    }
}
