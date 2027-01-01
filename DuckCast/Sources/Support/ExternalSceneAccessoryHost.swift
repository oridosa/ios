import SwiftUI
import UIKit

/// v0.3.12 빌드 22 — iOS 27 부터 비대화형 외부 디스플레이 씬(`windowExternalDisplayNonInteractive`)은
/// 앱이 `UIViewController.registerSceneAccessory(_:)` 로 `UISceneAccessory.externalNonInteractive(sceneConfiguration:)`
/// 를 등록해야만 시스템이 연결해 준다(이전 iOS 는 Info.plist `UIApplicationSceneManifest` 로 자동 연결).
///
/// SwiftUI 화면 트리(`RootView`) 안에 보이지 않는 호스트 컨트롤러 하나를 두고, 그 `viewDidLoad` 에서 등록한다.
/// 등록 결과(`UISceneAccessoryRegistration`)는 `ExternalDisplayManager` 가 붙잡고 `isEnabled` 로 켜고 끈다
/// (`둘 다`·`TV만` = 켬, `끄기` = 끔).
struct ExternalSceneAccessoryHost: UIViewControllerRepresentable {
    let manager: ExternalDisplayManager

    func makeUIViewController(context: Context) -> ExternalSceneAccessoryHostController {
        let controller = ExternalSceneAccessoryHostController()
        controller.manager = manager
        return controller
    }

    func updateUIViewController(_ uiViewController: ExternalSceneAccessoryHostController, context: Context) {
        uiViewController.manager = manager
        uiViewController.installSceneAccessoryIfNeeded()
    }
}

/// 앱의 본 화면(SwiftUI 루트) 안에 숨어 있는 컨트롤러 — 하는 일은 iOS 27 외부 디스플레이 씬 부속(accessory) 등록 하나뿐이다.
final class ExternalSceneAccessoryHostController: UIViewController {
    weak var manager: ExternalDisplayManager?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        installSceneAccessoryIfNeeded()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        installSceneAccessoryIfNeeded()
    }

    /// iOS 27 이상에서 한 번만 `UISceneAccessory` 를 등록한다. (iOS 26 이하는 Info.plist 선언으로 자동 연결)
    func installSceneAccessoryIfNeeded() {
        guard #available(iOS 27.0, *) else { return }
        guard let manager = manager, !manager.hasSceneAccessoryRegistration else { return }
        // 어떤 씬을 띄울지 — 대리자(`ExternalDisplaySceneDelegate`)가 TV 전용 창을 붙인다.
        let configuration = UISceneConfiguration()
        configuration.delegateClass = ExternalDisplaySceneDelegate.self
        let accessory = UISceneAccessory.externalNonInteractive(sceneConfiguration: configuration)
        let registration = registerSceneAccessory(accessory)
        manager.adoptSceneAccessoryRegistration(registration)
    }
}
