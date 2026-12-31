import SwiftUI
import UIKit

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

/// v0.3.12 빌드 20 — 앱 전체의 백그라운드/복귀 알림 이름.
/// `UIBackgroundModes: audio` 로 링크 영상 AirPlay 를 잠금·다른 앱 전환에서도 이어 가려면,
/// 앱이 뒤로 갈 때(`applicationDidEnterBackground`)와 앞으로 나올 때(`applicationWillEnterForeground`)를
/// 빠짐없이 받아 `DuckCastSession` 이 플레이어·오디오 세션·화면을 맞추게 한다.
/// (AppDelegate 가 이 이름으로 알림을 보내고, RootView 의 `scenePhase` 와 함께 받는다 —
///  `DuckCastSession.handleAppBackground/handleAppActive` 는 여러 번 불려도 안전하다.)
extension AppDelegate {
    static let didEnterBackgroundNotification = Notification.Name("duckcast.app.didEnterBackground")
    static let willEnterForegroundNotification = Notification.Name("duckcast.app.willEnterForeground")
}
