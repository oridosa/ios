import UIKit

/// v0.3.12 — AirPlay 미러링(화면 미러링)은 `UIWindowSceneSessionRoleExternalDisplayNonInteractive` 씬을,
/// USB-C ↔ HDMI 같은 유선 외부 화면은 `UIWindowSceneSessionRoleExternalDisplay` 씬을 만든다.
///
/// v0.3.12 빌드 22 — **iOS 27 부터** 비대화형(`windowExternalDisplayNonInteractive`) 씬은 Info.plist 나
/// `configurationForConnecting` 만으로 오지 않는다. 앱의 본 화면 안 숨은 컨트롤러
/// (`ExternalSceneAccessoryHostController`)가 `UIViewController.registerSceneAccessory(_:)` 로
/// `UISceneAccessory.externalNonInteractive(sceneConfiguration:)` 를 등록해야 시스템이 연결해 준다.
/// (iOS 26 이하 호환을 위해 Info.plist `UIApplicationSceneManifest` 와 아래 대리자 배선은 그대로 둔다.)
/// 실제 창 생성·영상 레이어 옮기기는 `ExternalDisplayManager` 가 맡는다.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let role = connectingSceneSession.role
        if role == .windowExternalDisplayNonInteractive {
            if #available(iOS 27.0, *) {
                // iOS 27+ — 이 역할은 `UISceneAccessory` 등록(`ExternalSceneAccessoryHost`)으로만 받는다(Apple 문서).
                // 여기서 역할별 설정을 돌려주지 않고 기본 설정을 그대로 넘긴다.
                return UISceneConfiguration(name: nil, sessionRole: role)
            }
            let configuration = UISceneConfiguration(name: "DuckCast External Display", sessionRole: role)
            configuration.delegateClass = ExternalDisplaySceneDelegate.self
            return configuration
        }
        if role == .windowExternalDisplay {
            // 유선 확장 디스플레이(대화형) — 예전처럼 씬 설정으로 받는다.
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
