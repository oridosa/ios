import UIKit

/// v0.3.12 — AirPlay 미러링(화면 미러링)은 `UIWindowSceneSessionRoleExternalDisplayNonInteractive` 씬을,
/// USB-C ↔ HDMI 같은 유선 외부 화면은 `UIWindowSceneSessionRoleExternalDisplay` 씬을 만든다.
/// SwiftUI `App` 생명주기에서는 Info.plist 의 `UIApplicationSceneManifest → UISceneConfigurations` 에
/// 이 역할들을 선언해야 시스템이 외부 화면 씬을 앱에 넘겨준다(선언이 없으면 그냥 4:3 아이패드 화면을 미러링한다).
/// 실제 창 생성·영상 레이어 옮기기는 `ExternalDisplayManager` 가 맡는다.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let role = connectingSceneSession.role
        if role == .windowExternalDisplayNonInteractive || role == .windowExternalDisplay {
            let configuration = UISceneConfiguration(name: "DuckCast External Display", sessionRole: role)
            configuration.delegateClass = ExternalDisplaySceneDelegate.self
            return configuration
        }
        return UISceneConfiguration(name: nil, sessionRole: role)
    }

    /// v0.3.12 빌드 20 — 잠금·다른 앱 전환으로 앱이 뒤로 갈 때.
    /// 링크 영상 AirPlay 유지·백그라운드 절전 판단을 `DuckCastSession` 에 알린다.
    func applicationDidEnterBackground(_ application: UIApplication) {
        NotificationCenter.default.post(name: AppDelegate.didEnterBackgroundNotification, object: nil)
    }

    /// v0.3.12 빌드 20 — 앱이 다시 앞으로 나올 때(잠금 해제·다른 앱에서 복귀).
    func applicationWillEnterForeground(_ application: UIApplication) {
        NotificationCenter.default.post(name: AppDelegate.willEnterForegroundNotification, object: nil)
    }
}

/// 외부 디스플레이 씬이 붙을 때 UIKit 이 부르는 대리자.
/// 매니저에게 씬을 넘겨 TV 전용 창(영상 레이어만 꽉 차게)을 만들게 한다.
final class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        ExternalDisplayManager.current?.handleExternalScene(windowScene)
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        guard let windowScene = scene as? UIWindowScene else { return }
        ExternalDisplayManager.current?.handleExternalScene(windowScene)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        guard let windowScene = scene as? UIWindowScene else { return }
        ExternalDisplayManager.current?.handleSceneDisconnect(windowScene)
    }
}
