import UIKit
import AVFoundation
import QuartzCore

/// 아이패드에 USB-C ↔ HDMI 같은 외부 화면이 붙거나 **AirPlay 화면 미러링**을 켜면
/// 그 TV 에 별도 `UIWindow` 를 띄워 UI 없이 PC 영상 원본 비율 그대로 꽉 차게 보낸다.
/// - 영상을 그리는 `AVSampleBufferDisplayLayer` 를 외부 창으로 옮긴다(레이어 하나는 한 곳에만 그려진다).
/// - 아이패드 화면은 마우스 패드·리모컨으로 쓴다(세션에서 자동으로 마우스 패드 모드로 바꾼다).
/// - 마우스 패드 모드면 외부 TV 위에도 가상 커서를 그린다.
///
/// v0.3.12 — AirPlay 미러링은 `UIWindowSceneSessionRoleExternalDisplayNonInteractive` 씬(16:9)으로 들어온다.
/// Info.plist 의 `UIApplicationSceneManifest → UISceneConfigurations` 와 `AppDelegate`·`ExternalDisplaySceneDelegate` 가
/// 이 씬을 받아 준다. 링크 영상 AirPlay(`mediaPlayer.isExternalPlaybackActive`)나 앱 안 영상 재생 중에는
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

    /// v0.3.12 빌드 21 — 지금 시스템이 넘겨준 외부 디스플레이 씬이 있는지, 창까지 붙었는지 1줄 진단.
    /// AirPlay 화면 미러링이 외부 씬을 안 주면 `외부 씬: 없음` 으로 나온다(그 경우 iPadOS 가 화면을 그대로 복제 중).
    private func diagnosticText() -> String {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let windowScene = scenes.first(where: { isExternalDisplay($0) }) else { return "외부 씬: 없음" }
        let screen = windowScene.screen
        let px = CGSize(width: screen.bounds.width * screen.scale, height: screen.bounds.height * screen.scale)
        let role = windowScene.session.role == .windowExternalDisplayNonInteractive ? "AirPlay·무선" : "유선"
        var text = "외부 씬: connected \(Int(px.width))×\(Int(px.height))"
        if window?.windowScene === windowScene {
            text += " · 창 생성됨"
        } else if holdsForMedia {
            text += " · 영상 재생 중이라 잠시 내림"
        } else {
            text += " · 창 없음"
        }
        return text + " · \(role)"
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
        if window?.windowScene === windowScene { publishDiagnostic(); return }
        if window != nil { tearDownWindow(notify: false) }
        if holdsForMedia { publishDiagnostic(); return }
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
        if holdsForMedia {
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

    private func connect(_ scene: UIWindowScene) {
        guard let session = session, window == nil, !holdsForMedia else { return }
        let viewController = ExternalDisplayViewController()
        let externalWindow = UIWindow(windowScene: scene)
        externalWindow.rootViewController = viewController
        externalWindow.backgroundColor = .black
        externalWindow.isHidden = false
        window = externalWindow
        controller = viewController
        viewController.attach(layer: session.player.displayLayer)
        session.externalDisplayChanged(true)
        publishDiagnostic()
    }

    private func tearDownWindow(notify: Bool) {
        controller?.detach()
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
