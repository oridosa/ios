import UIKit
import AVFoundation
import QuartzCore

/// v0.3.12 빌드 22 — TV(외부 디스플레이)로 PC 화면을 보내는 방식.
/// `화면 전환` 카드의 `TV 출력` 선택(사용자 설정 · `UserDefaults` `duckcast.externalOutputMode`).
enum ExternalOutputMode: String, CaseIterable, Identifiable {
    /// TV 에는 도구·테두리 없는 16:9 PC 화면만 꽉 차게, 아이패드에는 지금과 같은 화면을 함께 보낸다(기본).
    case both
    /// TV 에만 PC 화면을 보내고 아이패드 영상 판은 비운다(마우스 패드·리모컨용 · 발열·배터리 절약).
    case tvOnly
    /// 외부 TV 로 보내지 않는다(아이패드 화면만).
    case off

    var id: String { rawValue }

    var label: String {
        switch self {
        case .both: return "둘 다"
        case .tvOnly: return "TV만"
        case .off: return "끄기"
        }
    }

    var hint: String {
        switch self {
        case .both:
            return "TV에는 도구·테두리 없는 16:9 PC 화면만 꽉 차게, 아이패드에는 지금과 같은 화면을 함께 보여요. (AirPlay 화면 미러링 · USB-C HDMI)"
        case .tvOnly:
            return "TV에만 PC 화면을 보내고 아이패드 영상 판은 비워요. 아이패드는 마우스 패드·리모컨으로 쓰고 발열·배터리를 아껴요."
        case .off:
            return "외부 TV로 보내지 않고 아이패드 화면만 보여요."
        }
    }
}

/// 아이패드에 USB-C ↔ HDMI 같은 외부 화면이 붙거나 **AirPlay 화면 미러링**을 켜면
/// 그 TV 에 별도 `UIWindow` 를 띄워 UI 없이 PC 영상 원본 비율 그대로 꽉 차게 보낸다.
///
/// v0.3.12 — AirPlay 미러링은 `UIWindowSceneSessionRoleExternalDisplayNonInteractive` 씬(16:9)으로 들어온다.
/// - iOS 26 이하: Info.plist 의 `UIApplicationSceneManifest → UISceneConfigurations` 와 `AppDelegate` 가
///   이 씬을 받아 준다.
/// - **iOS 27 이상**: 시스템이 외부 씬을 자동으로 연결하지 않는다. 앱의 본 화면(`RootView`) 안에 숨은
///   호스트 컨트롤러(`ExternalSceneAccessoryHostController`)가 `UIViewController.registerSceneAccessory(_:)` 로
///   `UISceneAccessory.externalNonInteractive(sceneConfiguration:)` 를 등록해야만 씬이 연결된다.
///   등록 결과(`UISceneAccessoryRegistration`)는 이 매니저가 붙잡고 `isEnabled` 로 켜고 끈다.
///
/// v0.3.12 빌드 22 — TV 출력 방식 세 가지(기본 `둘 다`):
/// - `둘 다`: TV 창에는 **두 번째 레이어**(`StreamPlayer.externalDisplayLayer`)로 같은 프레임을 보내 TV 에는
///   PC 화면만 꽉 차게 나오고, 아이패드 화면은 지금과 같은 화면(영상 + 도구)을 그대로 유지한다.
/// - `TV만`: 예전처럼 `StreamPlayer.displayLayer` 하나를 TV 창으로 옮긴다. 아이패드 영상 판은 비고
///   마우스 패드·리모컨으로 쓴다(발열·배터리 절약).
/// - `끄기`: 외부 TV 로 보내지 않는다(iOS 27 은 등록을 `isEnabled = false` 로 내려 둔다).
///
/// 링크 영상 AirPlay(`mediaPlayer.isExternalPlaybackActive`)나 앱 안 영상 재생 중에는
/// TV 를 가로채지 않도록 외부 창을 잠시 내려 둔다.
final class ExternalDisplayManager {
    /// 외부 디스플레이 씬 대리자(`ExternalDisplaySceneDelegate`)가 이 매니저를 찾을 수 있게 둔다.
    static weak var current: ExternalDisplayManager?

    weak var session: DuckCastSession?

    private var window: UIWindow?
    private var controller: ExternalDisplayViewController?
    private var scene: UIWindowScene?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    /// v0.3.12 빌드 22 — iOS 27 `UISceneAccessory` 등록 결과(`UISceneAccessoryRegistration`). iOS 27 미만에서는 nil.
    /// (타입에 `@available(iOS 27.0, *)` 가 붙어 있어 저장 속성은 `AnyObject` 로 두고 필요할 때 캐스팅한다.)
    private var sceneAccessoryRegistration: AnyObject?
    /// 지금 TV 창에 붙인 레이어가 TV 전용 보조 레이어(`둘 다`)인지. false 면 아이패드 레이어를 옮긴 것(`TV만`).
    private var usingSecondaryLayer = false

    private var outputMode: ExternalOutputMode { session?.externalOutputMode ?? .both }

    func start(session: DuckCastSession) {
        self.session = session
        ExternalDisplayManager.current = self
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        let names: [Notification.Name] = [UIScene.willConnectNotification,
                                         UIScene.didActivateNotification,
                                         UIScene.didDisconnectNotification]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self = self else { return }
                guard let scene = note.object as? UIWindowScene else { return }
                if name == UIScene.didDisconnectNotification {
                    self.handleSceneDisconnect(scene)
                } else {
                    self.handleExternalScene(scene)
                }
                self.publishDiagnostic()
            }
            observers.append(token)
        }
        // v0.3.12 빌드 21 — 앱이 앞으로 나올 때마다 외부 씬 진단을 다시 읽는다.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        })
        publishDiagnostic()
    }

    private func isExternalDisplay(_ scene: UIWindowScene) -> Bool {
        let role = scene.session.role.rawValue.lowercased()
        return role.contains("externaldisplay")
    }

    // MARK: - v0.3.12 빌드 22 — iOS 27 `UISceneAccessory` 등록

    /// 숨은 호스트 컨트롤러가 `registerSceneAccessory(_:)` 로 받아 온 등록을 붙잡아 둔다.
    @available(iOS 27.0, *)
    func adoptSceneAccessoryRegistration(_ registration: UISceneAccessoryRegistration) {
        guard sceneAccessoryRegistration == nil else { return }
        sceneAccessoryRegistration = registration
        applySceneAccessoryEnabled()
        publishDiagnostic()
    }

    var hasSceneAccessoryRegistration: Bool { sceneAccessoryRegistration != nil }

    /// iOS 27 등록을 지금 TV 출력 모드에 맞춰 켜거나(`둘 다`·`TV만`) 끈다(`끄기`).
    private func applySceneAccessoryEnabled() {
        guard #available(iOS 27.0, *) else { return }
        guard let registration = sceneAccessoryRegistration as? UISceneAccessoryRegistration else { return }
        let enabled = outputMode != .off
        if registration.isEnabled != enabled {
            registration.isEnabled = enabled
        }
    }

    // MARK: - 진단 1줄

    /// v0.3.12 빌드 21 — 지금 시스템이 넘겨준 외부 디스플레이 씬이 있는지, 창까지 붙었는지 1줄 진단.
    /// v0.3.12 빌드 22 — TV 출력 모드와 iOS 27 `UISceneAccessory` 등록 상태(켬/끔·가능/대기)도 함께 보여 준다.
    /// AirPlay 화면 미러링이 외부 씬을 안 주면 `외부 씬: 없음` 으로 나온다(그 경우 iPadOS 가 화면을 그대로 복제 중).
    private func diagnosticText() -> String {
        let modeText = "TV출력 \(outputMode.label)"
        var registrationText = ""
        if #available(iOS 27.0, *) {
            if let registration = sceneAccessoryRegistration as? UISceneAccessoryRegistration {
                registrationText = " · iOS27 등록 \(registration.isEnabled ? "켬" : "끔")/\(registration.isAvailable ? "가능" : "대기")"
            } else {
                registrationText = " · iOS27 등록 안 됨"
            }
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let windowScene = scenes.first(where: { isExternalDisplay($0) }) else {
            return "외부 씬: 없음 · \(modeText)\(registrationText)"
        }
        let screen = windowScene.screen
        let px = CGSize(width: screen.bounds.width * screen.scale, height: screen.bounds.height * screen.scale)
        let role = windowScene.session.role == .windowExternalDisplayNonInteractive ? "AirPlay·무선" : "유선"
        var text = "외부 씬: connected \(Int(px.width))×\(Int(px.height))"
        if window?.windowScene === windowScene {
            text += usingSecondaryLayer ? " · TV 창(따로 레이어)" : " · TV 창(아이패드 레이어)"
        } else if holdsForMedia {
            text += " · 영상 재생 중이라 잠시 내림"
        } else if outputMode == .off {
            text += " · TV출력 끄기"
        } else {
            text += " · 창 없음"
        }
        return text + " · \(role) · \(modeText)\(registrationText)"
    }

    /// 진단 1줄을 세션(UI)에 반영한다.
    private func publishDiagnostic() {
        let text = diagnosticText()
        if Thread.isMainThread {
            session?.updateExternalSceneDiagnostic(text)
        } else {
            DispatchQueue.main.async { [weak self] in self?.session?.updateExternalSceneDiagnostic(text) }
        }
    }

    /// 링크 영상 AirPlay·앱 안 영상 재생 동안에는 외부 TV 창을 내려 둔다.
    /// (영상 AirPlay 가 TV 를 직접 쓰는 중이면 가로채면 안 되고, 앱 영상 재생 중엔 PC 화면 레이어가 멈춰 있어
    ///  TV 에 얼어붙은 PC 화면이 나가 버린다.)
    private var holdsForMedia: Bool {
        guard let session = session else { return false }
        return session.mediaActive || session.mediaPlayer.isExternalPlaybackActive
    }

    /// 이미 붙어 있는 외부 화면이 있는지 다시 본다(RootView 가 화면에 뜰 때 부른다).
    func refresh() {
        var active: UIWindowScene?
        for candidate in UIApplication.shared.connectedScenes {
            guard let windowScene = candidate as? UIWindowScene else { continue }
            if isExternalDisplay(windowScene) {
                active = windowScene
                break
            }
        }
        if let active = active {
            handleExternalScene(active)
        } else if window != nil || scene != nil {
            disconnect()
        }
        publishDiagnostic()
    }

    /// 외부 디스플레이 씬이 붙었을 때(알림 또는 `ExternalDisplaySceneDelegate`) 부른다. 여러 번 불려도 안전하다.
    func handleExternalScene(_ windowScene: UIWindowScene) {
        guard isExternalDisplay(windowScene) else { return }
        if let current = scene, current !== windowScene {
            disconnect()
        }
        scene = windowScene
        if outputMode == .off || holdsForMedia {
            if window != nil { tearDownWindow(notify: true) }
            publishDiagnostic()
            return
        }
        if window?.windowScene === windowScene { publishDiagnostic(); return }
        if window != nil { tearDownWindow(notify: false) }
        connect(windowScene)
        publishDiagnostic()
    }

    /// 외부 디스플레이 씬이 끊겼을 때.
    func handleSceneDisconnect(_ windowScene: UIWindowScene) {
        if window?.windowScene === windowScene || scene === windowScene {
            disconnect()
        }
        publishDiagnostic()
    }

    /// 링크 영상 재생/AirPlay 상태가 바뀔 때 — 필요하면 외부 창을 내리거나 다시 붙인다.
    func mediaStateChanged() {
        if holdsForMedia || outputMode == .off {
            if window != nil { tearDownWindow(notify: true) }
            publishDiagnostic()
            return
        }
        if window == nil, let scene = scene,
           UIApplication.shared.connectedScenes.contains(where: { $0 === scene }) {
            connect(scene)
        }
        publishDiagnostic()
    }

    // MARK: - v0.3.12 빌드 22 — TV 출력 모드(둘 다 · TV만 · 끄기) 바뀔 때

    /// 사용자가 `둘 다`/`TV만`/`끄기` 를 바꿨을 때. 등록을 켜고 끄거나 TV 창을 다른 레이어로 다시 붙인다.
    func outputModeChanged() {
        applySceneAccessoryEnabled()
        guard let session = session else { return }
        let mode = session.externalOutputMode
        if mode == .off || holdsForMedia {
            if window != nil { tearDownWindow(notify: true) }
            publishDiagnostic()
            return
        }
        if let currentScene = scene,
           UIApplication.shared.connectedScenes.contains(where: { $0 === currentScene }) {
            let useSecondary = mode == .both
            if window == nil {
                connect(currentScene)
            } else if useSecondary != usingSecondaryLayer {
                // 레이어를 바꿔야 하면 TV 창을 내렸다가(아이패드 레이어는 제자리로 돌아온다) 그 씬에 다시 붙인다.
                tearDownWindow(notify: true)
                if UIApplication.shared.connectedScenes.contains(where: { $0 === currentScene }) {
                    connect(currentScene)
                }
            }
        }
        publishDiagnostic()
    }

    private func connect(_ scene: UIWindowScene) {
        guard let session = session, window == nil, !holdsForMedia, outputMode != .off else { return }
        let viewController = ExternalDisplayViewController()
        let externalWindow = UIWindow(windowScene: scene)
        externalWindow.rootViewController = viewController
        externalWindow.backgroundColor = .black
        externalWindow.isHidden = false
        // v0.3.12 빌드 22 — Apple 문서(외부 디스플레이 씬)대로 창을 붙이고 키 창으로 올린다.
        externalWindow.makeKeyAndVisible()
        window = externalWindow
        controller = viewController
        // `둘 다`: TV 에는 두 번째 레이어(같은 그림)를 붙이고 아이패드 레이어는 그대로 둔다.
        // `TV만`: 예전처럼 아이패드 레이어 하나를 TV 창으로 옮긴다(아이패드 영상 판은 비운다).
        let useSecondary = outputMode == .both
        let layer = useSecondary ? session.player.externalDisplayLayer : session.player.displayLayer
        viewController.attach(layer: layer)
        usingSecondaryLayer = useSecondary
        if useSecondary {
            session.player.setExternalSink(true)
        }
        session.externalDisplayChanged(true)
        publishDiagnostic()
    }

    private func tearDownWindow(notify: Bool) {
        controller?.detach()
        if usingSecondaryLayer {
            session?.player.setExternalSink(false)
        }
        usingSecondaryLayer = false
        window?.isHidden = true
        window = nil
        controller = nil
        if notify { session?.externalDisplayChanged(false) }
    }

    private func disconnect() {
        tearDownWindow(notify: true)
        scene = nil
    }

    /// 마우스 패드 모드일 때 외부 TV 위에도 가상 커서를 그린다.
    func updateCursor(point: CGPoint, visible: Bool, videoSize: CGSize) {
        controller?.updateCursor(x: point.x, y: point.y, visible: visible, videoSize: videoSize)
    }
}

/// 외부 TV 화면 — 검은 바탕에 PC 영상 레이어만 원본 비율(`resizeAspect`)로 꽉 차게 둔다.
final class ExternalDisplayViewController: UIViewController {
    private var videoLayer: CALayer?
    private let cursorLayer = CAShapeLayer()
    private var cursorPoint = CGPoint(x: 0.5, y: 0.5)
    private var cursorVisible = false
    private var videoSize: CGSize = .zero
    private let cursorSize = CGSize(width: 38, height: 57)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupCursor()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutVideo()
        layoutCursor()
    }

    func attach(layer: CALayer) {
        layer.removeFromSuperlayer()
        layer.transform = CATransform3DIdentity
        view.layer.addSublayer(layer)
        videoLayer = layer
        view.setNeedsLayout()
        view.layoutIfNeeded()
        layoutVideo()
    }

    func detach() {
        videoLayer?.removeFromSuperlayer()
        videoLayer = nil
    }

    private func layoutVideo() {
        guard let layer = videoLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        layer.frame = view.bounds
        if let display = layer as? AVSampleBufferDisplayLayer {
            display.videoGravity = .resizeAspect
        }
        CATransaction.commit()
    }

    private func setupCursor() {
        let w = cursorSize.width
        let h = cursorSize.height
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: h * 0.82))
        path.addLine(to: CGPoint(x: w * 0.24, y: h * 0.64))
        path.addLine(to: CGPoint(x: w * 0.42, y: h))
        path.addLine(to: CGPoint(x: w * 0.60, y: h * 0.92))
        path.addLine(to: CGPoint(x: w * 0.43, y: h * 0.56))
        path.addLine(to: CGPoint(x: w * 0.72, y: h * 0.56))
        path.close()
        cursorLayer.path = path.cgPath
        cursorLayer.fillColor = UIColor.white.cgColor
        cursorLayer.strokeColor = UIColor.black.cgColor
        cursorLayer.lineWidth = 2.0
        cursorLayer.lineJoin = .round
        cursorLayer.shadowColor = UIColor.black.cgColor
        cursorLayer.shadowOpacity = 0.5
        cursorLayer.shadowOffset = CGSize(width: 0, height: 2)
        cursorLayer.shadowRadius = 3
        cursorLayer.isHidden = true
        cursorLayer.zPosition = 10
        cursorLayer.contentsScale = UIScreen.main.scale
        view.layer.addSublayer(cursorLayer)
    }

    func updateCursor(x: CGFloat, y: CGFloat, visible: Bool, videoSize: CGSize) {
        cursorPoint = CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
        cursorVisible = visible
        if videoSize.width > 0 && videoSize.height > 0 {
            self.videoSize = videoSize
        }
        layoutCursor()
    }

    private func videoRect() -> CGRect {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return bounds }
        let size = (videoSize.width > 0 && videoSize.height > 0) ? videoSize : bounds.size
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                      width: width, height: height)
    }

    private func layoutCursor() {
        cursorLayer.isHidden = !cursorVisible
        guard cursorVisible else { return }
        let rect = videoRect()
        let anchor = CGPoint(x: rect.minX + cursorPoint.x * rect.width,
                             y: rect.minY + cursorPoint.y * rect.height)
        // 화살표 꼭짓점(tip)이 화면 오른쪽/아래 끝까지 닿게 한다.
        let maxX = max(0, view.bounds.maxX - 2)
        let maxY = max(0, view.bounds.maxY - 2)
        let x = min(max(anchor.x, 0), maxX)
        let y = min(max(anchor.y, 0), maxY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursorLayer.frame = CGRect(origin: CGPoint(x: x, y: y), size: cursorSize)
        CATransaction.commit()
    }
}
