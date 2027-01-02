import SwiftUI
import UIKit
import AVFoundation
import CoreMedia
import QuartzCore

/// 네이티브 영상 표면(AVSampleBufferDisplayLayer) + 손가락 제스처를 PC 마우스로 바꿔 보낸다.
///
/// v0.3.0
/// - 기본(직접 터치): 탭=클릭, 0.35초 길게 누른 채 밀기=드래그, 한 손가락 스와이프=휠 스크롤,
///   두 손가락 핀치=화면 1~4배 확대(확대 중 두 손가락으로 끌면 팬, 더블탭/버튼으로 1배 복귀).
/// - 마우스 패드 모드: 가상 커서 이동·탭 클릭·두 손가락 우클릭·두 손가락 휠 스크롤,
///   0.35초 길게 누른 뒤 밀기=드래그. 끄는 동안 손가락 자리에 링과 방향 화살표가 뜬다.
/// - 마우스 패드 화살표 꼭짓점(tip)이 화면 오른쪽/아래 끝까지 닿는다.
/// - 외부 TV 로 영상 레이어가 옮겨가면(`externalDisplayConnected`) 이 표면은 패드/리모컨이 된다.
struct VideoSurfaceView: UIViewRepresentable {
    @ObservedObject var session: DuckCastSession
    /// v0.3.14 빌드 30 — 아이패드 상·하단 단축모음 바가 덮는 높이(화면 좌표).
    /// 원본 비율(`aspectFit`)·미확대일 때만 영상을 이 사이(안전 밴드)에 맞춘다.
    var barTopInset: CGFloat = 0
    var barBottomInset: CGFloat = 0

    func makeUIView(context: Context) -> PlayerSurfaceView {
        let view = PlayerSurfaceView(session: session)
        view.setBarInsets(top: barTopInset, bottom: barBottomInset)
        return view
    }

    func updateUIView(_ uiView: PlayerSurfaceView, context: Context) {
        uiView.session = session
        uiView.setFitMode(session.fitMode)
        uiView.setVideoSize(session.videoSize)
        uiView.setTouchpad(session.touchpadMode)
        uiView.setBarInsets(top: barTopInset, bottom: barBottomInset)
        uiView.setZoom(scale: session.zoomScale, pan: session.zoomPan)
        uiView.setVideoDetached(session.externalTakesOverIPad)
        uiView.setLocked(session.uiLocked)
        uiView.refreshCursor()
    }
}

final class PlayerSurfaceView: UIView, UIGestureRecognizerDelegate {
    weak var session: DuckCastSession?
    private let displayLayer: AVSampleBufferDisplayLayer
    private var fitMode: VideoFitMode = .aspectFit
    private var videoSize: CGSize = .zero
    private var touchpadMode = false
    private var videoDetached = false
    private var locked = false
    /// v0.3.14 빌드 30 — 상·하단 단축모음 바가 덮는 높이(화면 좌표).
    /// 원본 비율·미확대일 때 영상을 이 사이(안전 밴드)에 맞춰 맨 아래 윈도우 작업표시줄까지 다 보이게 한다.
    private var topBarInset: CGFloat = 0
    private var bottomBarInset: CGFloat = 0

    // 직접 터치 모드 제스처
    private var tapRecognizer: UITapGestureRecognizer!
    private var doubleTapRecognizer: UITapGestureRecognizer!
    private var longPressRecognizer: UILongPressGestureRecognizer!
    private var panRecognizer: UIPanGestureRecognizer!
    /// v0.3.13 빌드 24 — 블루투스 마우스(간접 포인터) 왼쪽 단추 클릭-드래그 전용. 즉시 PC 드래그로 보낸다.
    private var pointerDragRecognizer: UIPanGestureRecognizer!
    private var pinchRecognizer: UIPinchGestureRecognizer!
    // 마우스 패드 모드 제스처
    private var padPanRecognizer: UIPanGestureRecognizer!
    private var padLongPressRecognizer: UILongPressGestureRecognizer!
    private var padTapRecognizer: UITapGestureRecognizer!
    private var padTwoFingerTapRecognizer: UITapGestureRecognizer!
    private var padTwoFingerPanRecognizer: UIPanGestureRecognizer!
    /// v0.3.4 (#767) — 블루투스 마우스 오른쪽 단추(secondary click).
    private var secondaryTapRecognizer: UITapGestureRecognizer!
    /// v0.3.12 빌드 22 — 블루투스 마우스 가운데(휠) 단추(middle click · `UIEvent.ButtonMask` 1<<2).
    private var tertiaryTapRecognizer: UITapGestureRecognizer!
    /// v0.3.14 빌드 29 — 블루투스 마우스(간접 포인터) 호버. 클릭하지 않고 마우스만 올려놓아도
    /// 가상 화살표(0ms 로컬)와 PC 좌표(30ms 쓰로틀)가 따라온다.
    private var hoverRecognizer: UIHoverGestureRecognizer!
    /// v0.3.14 빌드 29 — 마우스 호버가 지금 이 화면 위에 있는지(일반 모드 · 블루투스 마우스).
    private var pointerHovering = false
    /// 핀치가 도는 동안에는 pan 이 확대 화면을 함부로 밀지 않는다(확대 중 화면이 튀던 원인).
    private var pinching = false
    private var lastPinchEnd = Date.distantPast

    // 이동 명령 쓰로틀(약 30ms) — 손을 뗀 마지막 좌표는 버리지 않고 반드시 보낸다.
    private var pendingMove: CGPoint?
    private var pendingMoveWork: DispatchWorkItem?
    private var lastMoveSent = Date.distantPast
    private let moveInterval: TimeInterval = 0.03
    /// 마우스 패드 감도 — 화면 폭만큼 밀면 커서가 그 1.5배쯤 움직인다.
    private let padGain: CGFloat = 1.5
    private var scrollAccumulator = CGPoint.zero
    /// v0.3.13 빌드 24 — 마지막 휠 이동의 부호 규약(손가락 자연 스크롤 `true` = `-delta`, 물리 마우스 휠 `false` = `+delta`)과 배율.
    /// 손을 뗄 때 남은 이동량(`flushScrollRemainder`)도 같은 규약으로 보내야 해서 기억해 둔다.
    private var scrollInvert = true
    private var scrollScaleUsed = WheelTuning.fingerScale
    /// v0.3.13 — 휠 스크롤을 너무 자주(WS 홍수) 보내지 않도록 마지막 발송 시각.
    private var lastWheelSentAt: CFTimeInterval = 0

    // MARK: - v0.3.13 — 휠 스크롤 반응성 개선 (인덕 님 `"앱내에서 휠이 촥촥 안돌아가는데"`, `"즉시모드에서"`)
    /// PC `duckcast/control.py` `wheel()` 은 `delta / 100` 을 노치 수로 본다(±120 = 한 칸, `fine` 이면 소수 노치도 그대로).
    /// - 물리 마우스 휠·트랙패드 스크롤(`scrollDriven`): 예전 1pt→1단위(1노치에 100pt)라 너무 느렸다 → 1pt→3단위(약 33pt에 1노치).
    /// - 손가락 스와이프: 예전 18pt마다 4배(비-fine 으로 반올림) → 9pt마다 8배(`fine`) 로 뚝뚝 끊김 제거(약 12.5pt에 1노치).
    /// - 마우스 패드 두 손가락: 예전 20pt마다 5배 → 10pt마다 8배(`fine`).
    /// - 보낸 만큼만 빠고 남은 이동량은 버리지 않고 이어 쓴다 · 손을 떼면 남은 양도 함께 보낸다.
    private enum WheelTuning {
        static let scrollScale: Double = 3.0
        static let scrollThreshold: CGFloat = 2
        static let fingerScale: Double = 8.0
        static let fingerThreshold: CGFloat = 9
        static let padTwoFingerScale: Double = 8.0
        static let padTwoFingerThreshold: CGFloat = 10
        /// 같은 시간 안(12ms)에 겹쳐 들어온 이동은 모아서 한 번에 보낸다(WS 과부하 방지 · 최대 ~80발/초).
        static let minInterval: CFTimeInterval = 0.012
        /// PC 가 한 번에 ±5노치(±500단위)까지 받는다.
        static let maxUnits: Double = 500
    }

    // 방금 드래그를 마쳐서 탭을 무시할 시각
    private var lastDragEnd = Date.distantPast
    private var padDragging = false
    /// v0.3.13 빌드 24 — 간접 포인터 클릭-드래그가 실제로 dragDown 을 보냈는지.
    private var pointerDragging = false

    // 확대(핀치 줌)
    private var zoomScale: CGFloat = 1.0
    private var zoomPan: CGPoint = .zero
    private var pinchStartZoom: CGFloat = 1.0
    private var pinchStartPan: CGPoint = .zero
    private let maxZoom: CGFloat = 4.0

    // 가상 커서 포인터(앱이 직접 그린다 — 창 보내기 화면에는 PC 마우스 커서가 안 보이므로)
    private let cursorLayer = CAShapeLayer()
    private let cursorSize = CGSize(width: 24, height: 36)

    // 마우스 패드 조이스틱 느낌 방향 이펙트
    private let padRingLayer = CAShapeLayer()
    private let padTailLayer = CAShapeLayer()
    private let padRingRadius: CGFloat = 32

    init(session: DuckCastSession) {
        self.session = session
        self.displayLayer = session.player.displayLayer
        super.init(frame: .zero)
        backgroundColor = .black
        // v0.3.9 — 두 손가락으로 확대해도 영상 창 바깥(사이드바·여백)으로 절대 튀어나가지 않게 이 차원에서 잘라 낸다.
        clipsToBounds = true
        isMultipleTouchEnabled = true
        displayLayer.videoGravity = .resizeAspect
        layer.addSublayer(displayLayer)
        setupCursorLayer()
        setupPadEffectLayers()
        setupGestures()
        layoutDisplayLayer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutDisplayLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        padRingLayer.frame = bounds
        padTailLayer.frame = bounds
        CATransaction.commit()
        if !videoDetached { applyTransform() }
        positionCursorLayer()
    }

    private func layoutDisplayLayer() {
        guard !videoDetached else { return }
        let box = videoBox()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.bounds = CGRect(origin: .zero, size: box.size)
        displayLayer.position = CGPoint(x: box.midX, y: box.midY)
        CATransaction.commit()
    }

    /// v0.3.14 빌드 30 — 확대(핀치)·이동이 걸려 있는지.
    private var isZoomedOrPanned: Bool {
        zoomScale > 1.0001 || abs(zoomPan.x) >= 0.01 || abs(zoomPan.y) >= 0.01
    }

    /// v0.3.14 빌드 30 — 영상을 그리는 상자(뷰 좌표).
    /// - 원본 비율(`aspectFit`)이고 확대 전: 상·하단 단축모음 바 사이의 안전 밴드에 맞춘다
    ///   (16:9 PC 화면 맨 아래 윈도우 작업표시줄까지 100% 보이게).
    /// - 가득 채우기(`aspectFill`)·늘리기(`fill`)·확대/이동 중: 빌드 29처럼 화면 전체(단축모음 바 뒤·안전 영역까지)가 기준이다.
    private func videoBox() -> CGRect {
        guard fitMode == .aspectFit, !isZoomedOrPanned else { return bounds }
        let top = min(max(0, topBarInset), max(0, bounds.height - 1))
        let bottom = min(max(0, bottomBarInset), max(0, bounds.height - top - 1))
        return CGRect(x: bounds.minX, y: bounds.minY + top,
                      width: bounds.width, height: bounds.height - top - bottom)
    }

    /// 상·하단 단축모음 바 높이가 바뀌면 다시 배치한다(바 숨김/꺼냄·회전·세션 전환).
    func setBarInsets(top: CGFloat, bottom: CGFloat) {
        let t = max(0, top)
        let b = max(0, bottom)
        if abs(topBarInset - t) < 0.5 && abs(bottomBarInset - b) < 0.5 { return }
        topBarInset = t
        bottomBarInset = b
        if !videoDetached {
            layoutDisplayLayer()
            applyTransform()
        }
        positionCursorLayer()
    }

    /// 외부 TV 로 영상 레이어가 나갔거나 돌아올 때.
    func setVideoDetached(_ detached: Bool) {
        guard videoDetached != detached else { return }
        videoDetached = detached
        if detached {
            displayLayer.transform = CATransform3DIdentity
            if displayLayer.superlayer === layer {
                displayLayer.removeFromSuperlayer()
            }
        } else {
            if displayLayer.superlayer == nil {
                layer.insertSublayer(displayLayer, at: 0)
            }
            displayLayer.videoGravity = fitMode.gravity
            layoutDisplayLayer()
            applyTransform()
        }
    }

    /// v0.3.3 — 잠금모드면 영상 표면도 터치를 받지 않는다(위에 잠금막이 덮인다).
    func setLocked(_ on: Bool) {
        guard locked != on else { return }
        locked = on
        isUserInteractionEnabled = !on
        if on {
            cancelActiveGestures()
            endPointerHover(flush: false)
        }
    }

    // MARK: - 손가락 닿음 → 조작 감지(저지연)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if touches.contains(where: { $0.type == .direct }) {
            // v0.3.14 빌드 29 — 호버 중에 손가락 터치로 바뀌면 호버 화살표를 안전하게 내린다.
            endPointerHover(flush: true)
        }
        session?.noteUserInteraction()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        session?.noteUserInteraction()
    }

    // MARK: - 가상 커서 그리기

    private func setupCursorLayer() {
        let path = UIBezierPath()
        appendCursorPath(to: path, size: cursorSize)
        cursorLayer.path = path.cgPath
        cursorLayer.fillColor = UIColor.white.cgColor
        cursorLayer.strokeColor = UIColor.black.cgColor
        cursorLayer.lineWidth = 1.6
        cursorLayer.lineJoin = .round
        cursorLayer.shadowColor = UIColor.black.cgColor
        cursorLayer.shadowOpacity = 0.45
        cursorLayer.shadowOffset = CGSize(width: 0, height: 1.5)
        cursorLayer.shadowRadius = 2.5
        cursorLayer.isHidden = true
        cursorLayer.zPosition = 10
        cursorLayer.contentsScale = UIScreen.main.scale
        layer.addSublayer(cursorLayer)
    }

    private func appendCursorPath(to path: UIBezierPath, size: CGSize) {
        let w = size.width
        let h = size.height
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: h * 0.82))
        path.addLine(to: CGPoint(x: w * 0.24, y: h * 0.64))
        path.addLine(to: CGPoint(x: w * 0.42, y: h))
        path.addLine(to: CGPoint(x: w * 0.60, y: h * 0.92))
        path.addLine(to: CGPoint(x: w * 0.43, y: h * 0.56))
        path.addLine(to: CGPoint(x: w * 0.72, y: h * 0.56))
        path.close()
    }

    private func positionCursorLayer() {
        guard let session = session else { return }
        // v0.3.14 빌드 29 — 마우스 패드(`touchpadMode`)뿐 아니라 블루투스 마우스 호버(`pointerHovering`)일 때도
        // 화살표를 보여 준다. 일반 모드 TV 미러링에서도 화살표가 선명하게 보인다.
        let showCursor = touchpadMode || pointerHovering
        cursorLayer.isHidden = !showCursor
        if showCursor {
            // 영상 안 비율 좌표 → 지금 화면에 그려지는 위치(확대·팬 반영). 확대 중에도 클릭 지점과 화살표가 겹친다.
            let anchor = screenPoint(forNormalized: session.cursorPoint)
            // 화살표 꼭짓점(tip)이 오른쪽/아래 끝(bounds.maxX - 2, bounds.maxY - 2)까지 닿게 한다.
            // (화살표 몸통은 화면 밖으로 조금 나가도 된다 — PC 로 보내는 좌표는 그대로.)
            let maxX = max(bounds.minX, bounds.maxX - 2)
            let maxY = max(bounds.minY, bounds.maxY - 2)
            let x = min(max(anchor.x, bounds.minX), maxX)
            let y = min(max(anchor.y, bounds.minY), maxY)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cursorLayer.frame = CGRect(origin: CGPoint(x: x, y: y), size: cursorSize)
            CATransaction.commit()
        }
        // 외부 TV 위에도 같은 위치에 가상 커서를 그린다.
        // - 마우스 패드(`touchpadMode`): `TV만` 모드에서만 (기존) — `둘 다` 모드의 TV 에는 PC 화면만 깨끗하게 보낸다.
        // - v0.3.14 빌드 29 — 블루투스 마우스 호버(`pointerHovering`)는 일반 모드 TV 미러링(`둘 다`)에서도 화살표를 보여 준다.
        let tvCursorVisible = showCursor
            && (session.externalTakesOverIPad || pointerHovering)
            && session.controlEnabled && session.pcState.controlAllowed
        session.externalDisplay.updateCursor(point: session.cursorPoint,
                                              visible: tvCursorVisible,
                                              videoSize: videoSize)
    }

    /// v0.3.14 빌드 29 — 영상 안 비율 좌표(0~1) → 지금 화면에 그려지는 위치(확대·팬 반영).
    /// `normalized(_:)` 의 역변환으로, 호버 화살표가 실제 영상 위치(터치·클릭 좌표)와 정확히 겹치게 한다.
    private func screenPoint(forNormalized point: CGPoint) -> CGPoint {
        let rect = contentRect()
        guard rect.width > 0, rect.height > 0 else { return CGPoint(x: bounds.midX, y: bounds.midY) }
        let p = CGPoint(x: rect.minX + point.x * rect.width,
                        y: rect.minY + point.y * rect.height)
        if !isZoomedOrPanned { return p }
        // 확대·이동 중에는 상자가 화면 전체(bounds)라 중심도 화면 중심과 같다.
        let box = videoBox()
        let center = CGPoint(x: box.midX, y: box.midY)
        return CGPoint(x: center.x + zoomPan.x + (p.x - center.x) * zoomScale,
                       y: center.y + zoomPan.y + (p.y - center.y) * zoomScale)
    }

    /// 바깥(영상 크기·꽉 채우기 변화)에서 커서 위치를 다시 잡아 달라고 부른다.
    func refreshCursor() {
        positionCursorLayer()
    }

    // MARK: - 마우스 패드 방향 이펙트(링 + 방향 화살표)

    private func setupPadEffectLayers() {
        padRingLayer.fillColor = UIColor.white.withAlphaComponent(0.10).cgColor
        padRingLayer.strokeColor = UIColor.white.withAlphaComponent(0.55).cgColor
        padRingLayer.lineWidth = 2
        padRingLayer.opacity = 0
        padRingLayer.zPosition = 8
        padRingLayer.contentsScale = UIScreen.main.scale
        padRingLayer.frame = bounds
        layer.addSublayer(padRingLayer)

        padTailLayer.fillColor = nil
        padTailLayer.strokeColor = UIColor.white.withAlphaComponent(0.78).cgColor
        padTailLayer.lineWidth = 3
        padTailLayer.lineCap = .round
        padTailLayer.lineJoin = .round
        padTailLayer.opacity = 0
        padTailLayer.zPosition = 9
        padTailLayer.contentsScale = UIScreen.main.scale
        padTailLayer.frame = bounds
        layer.addSublayer(padTailLayer)
    }

    private func updatePadEffect(at point: CGPoint, delta: CGPoint) {
        let radius = padRingRadius
        let ringPath = UIBezierPath(ovalIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                    width: radius * 2, height: radius * 2))
        let magnitude = hypot(delta.x, delta.y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        padRingLayer.removeAnimation(forKey: "fade")
        padTailLayer.removeAnimation(forKey: "fade")
        padRingLayer.frame = bounds
        padRingLayer.path = ringPath.cgPath
        padRingLayer.opacity = 1
        padTailLayer.frame = bounds
        if magnitude > 0.8 {
            let ux = delta.x / magnitude
            let uy = delta.y / magnitude
            let start = CGPoint(x: point.x + ux * (radius + 4), y: point.y + uy * (radius + 4))
            let length = min(30, 10 + magnitude * 0.4)
            let end = CGPoint(x: start.x + ux * length, y: start.y + uy * length)
            let head: CGFloat = 7
            let path = UIBezierPath()
            path.move(to: start)
            path.addLine(to: end)
            path.move(to: CGPoint(x: end.x - ux * head - uy * head * 0.7,
                                  y: end.y - uy * head + ux * head * 0.7))
            path.addLine(to: end)
            path.addLine(to: CGPoint(x: end.x - ux * head + uy * head * 0.7,
                                     y: end.y - uy * head - ux * head * 0.7))
            padTailLayer.path = path.cgPath
            padTailLayer.opacity = 1
        } else {
            padTailLayer.path = nil
            padTailLayer.opacity = 0
        }
        CATransaction.commit()
    }

    private func fadePadEffect() {
        fade(layer: padRingLayer)
        fade(layer: padTailLayer)
    }

    private func fade(layer: CAShapeLayer) {
        guard layer.opacity > 0.001 else { return }
        let from = layer.presentation()?.opacity ?? layer.opacity
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = 0
        animation.duration = 0.28
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "fade")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 0
        CATransaction.commit()
    }

    // MARK: - 모드 전환

    func setTouchpad(_ on: Bool) {
        guard touchpadMode != on else { return }
        if touchpadMode {
            // 마우스 패드에서 화면 직접 터치로 바꾸기 전에 밀려 있던 마지막 좌표를 보낸다.
            flushPendingMove()
        }
        if on {
            // 마우스 패드로 바꾸면 블루투스 마우스 호버 화살표는 내린다(패드 가상 커서가 주인공).
            endPointerHover(flush: true)
        }
        cancelActiveGestures()
        padDragging = false
        fadePadEffect()
        touchpadMode = on
        if on && (zoomScale > 1.0001 || zoomPan != .zero) {
            resetZoom(publish: true)
        }
        tapRecognizer.isEnabled = !on
        longPressRecognizer.isEnabled = !on
        panRecognizer.isEnabled = !on
        // 마우스 패드 모드에서는 간접 포인터 드래그도 패드 끌기(가상 커서 이동)가 맡는다.
        pointerDragRecognizer.isEnabled = !on
        pinchRecognizer.isEnabled = !on
        doubleTapRecognizer.isEnabled = !on && zoomScale > 1.0001
        padPanRecognizer.isEnabled = on
        padLongPressRecognizer.isEnabled = on
        padTapRecognizer.isEnabled = on
        padTwoFingerTapRecognizer.isEnabled = on
        padTwoFingerPanRecognizer.isEnabled = on
        cursorLayer.isHidden = !on
        if on {
            positionCursorLayer()
        } else {
            session?.externalDisplay.updateCursor(point: session?.cursorPoint ?? .zero, visible: false, videoSize: videoSize)
        }
    }

    private func cancelActiveGestures() {
        let all: [UIGestureRecognizer?] = [tapRecognizer, doubleTapRecognizer, longPressRecognizer, panRecognizer,
                                           pointerDragRecognizer, pinchRecognizer, padPanRecognizer, padLongPressRecognizer,
                                           padTapRecognizer, padTwoFingerTapRecognizer, padTwoFingerPanRecognizer,
                                           secondaryTapRecognizer, tertiaryTapRecognizer]
        pinching = false
        lastPinchEnd = Date()
        for recognizer in all.compactMap({ $0 }) where recognizer.state == .began || recognizer.state == .changed {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
    }

    // MARK: - 제스처 준비

    private func setupGestures() {
        tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapRecognizer.numberOfTapsRequired = 1
        tapRecognizer.numberOfTouchesRequired = 1

        doubleTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTapRecognizer.numberOfTapsRequired = 2
        doubleTapRecognizer.numberOfTouchesRequired = 1
        doubleTapRecognizer.isEnabled = false
        tapRecognizer.require(toFail: doubleTapRecognizer)

        longPressRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPressRecognizer.minimumPressDuration = 0.35
        longPressRecognizer.allowableMovement = 10

        panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panRecognizer.minimumNumberOfTouches = 1
        panRecognizer.maximumNumberOfTouches = 2
        // v0.3.4 · PC v0.10.3 (#767) — 블루투스 마우스 휠·트랙패드 두 손가락 스크롤을 받는다.
        panRecognizer.allowedScrollTypesMask = .all

        // v0.3.13 빌드 24 — 블루투스 마우스(간접 포인터) 왼쪽 단추 클릭-드래그 전용.
        // 휠 스크롤(터치 없음)은 받지 않고(`allowedScrollTypesMask = []`), 간접 포인터 터치만 받는다.
        pointerDragRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePointerDrag(_:)))
        pointerDragRecognizer.minimumNumberOfTouches = 1
        pointerDragRecognizer.maximumNumberOfTouches = 1
        pointerDragRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pointerDragRecognizer.allowedScrollTypesMask = []

        pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinchRecognizer.delegate = self

        padPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePadPan(_:)))
        padPanRecognizer.minimumNumberOfTouches = 1
        padPanRecognizer.maximumNumberOfTouches = 1

        padLongPressRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handlePadLongPress(_:)))
        padLongPressRecognizer.minimumPressDuration = 0.35
        padLongPressRecognizer.allowableMovement = 12

        padTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handlePadTap(_:)))
        padTapRecognizer.numberOfTapsRequired = 1
        padTapRecognizer.numberOfTouchesRequired = 1

        padTwoFingerPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePadTwoFingerPan(_:)))
        padTwoFingerPanRecognizer.minimumNumberOfTouches = 2
        padTwoFingerPanRecognizer.maximumNumberOfTouches = 2
        // v0.3.4 — 마우스 패드 모드에서도 마우스 휠(스크롤)을 받는다.
        padTwoFingerPanRecognizer.allowedScrollTypesMask = .all

        padTwoFingerTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handlePadTwoFingerTap(_:)))
        padTwoFingerTapRecognizer.numberOfTapsRequired = 1
        padTwoFingerTapRecognizer.numberOfTouchesRequired = 2
        padTwoFingerTapRecognizer.require(toFail: padTwoFingerPanRecognizer)

        // v0.3.4 (#767) — 블루투스 마우스 오른쪽 단추(secondary). 두 모드 모두에서 쓴다.
        secondaryTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleSecondaryTap(_:)))
        secondaryTapRecognizer.numberOfTapsRequired = 1
        secondaryTapRecognizer.numberOfTouchesRequired = 1
        secondaryTapRecognizer.buttonMaskRequired = .secondary
        secondaryTapRecognizer.cancelsTouchesInView = false
        secondaryTapRecognizer.delegate = self
        addGestureRecognizer(secondaryTapRecognizer)

        // v0.3.12 빌드 22 — 블루투스 마우스 가운데(휠) 단추. 왼쪽(.primary)·오른쪽(.secondary)과 버튼 마스크가 달라 겹치지 않는다.
        tertiaryTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTertiaryTap(_:)))
        tertiaryTapRecognizer.numberOfTapsRequired = 1
        tertiaryTapRecognizer.numberOfTouchesRequired = 1
        tertiaryTapRecognizer.buttonMaskRequired = UIEvent.ButtonMask(rawValue: 1 << 2)
        tertiaryTapRecognizer.cancelsTouchesInView = false
        tertiaryTapRecognizer.delegate = self
        addGestureRecognizer(tertiaryTapRecognizer)

        // v0.3.14 빌드 29 — 블루투스 마우스 호버(클릭 없이 마우스만 올려놓기).
        // 간접 포인터가 뷰 위를 지나가면 began/changed, 뷰 밖으로 나가면 ended 가 온다.
        hoverRecognizer = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        hoverRecognizer.delegate = self
        addGestureRecognizer(hoverRecognizer)

        let directRecognizers: [UIGestureRecognizer] = [tapRecognizer, doubleTapRecognizer, longPressRecognizer,
                                                        panRecognizer, pointerDragRecognizer, pinchRecognizer]
        for recognizer in directRecognizers {
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        let padRecognizers: [UIGestureRecognizer] = [padPanRecognizer, padLongPressRecognizer, padTapRecognizer,
                                                     padTwoFingerTapRecognizer, padTwoFingerPanRecognizer]
        for recognizer in padRecognizers {
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            recognizer.isEnabled = false
            addGestureRecognizer(recognizer)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        let pair = [gestureRecognizer, otherGestureRecognizer]
        // 호버는 터치 없는 포인터 이동이라 다른 제스처와 겹쳐도 막지 않는다.
        if pair.contains(where: { $0 === hoverRecognizer }) { return true }
        if pair.contains(where: { $0 === pinchRecognizer }) && pair.contains(where: { $0 === panRecognizer }) {
            return true
        }
        if pair.contains(where: { $0 === longPressRecognizer }) && pair.contains(where: { $0 === panRecognizer }) {
            return true
        }
        if pair.contains(where: { $0 === padLongPressRecognizer }) && pair.contains(where: { $0 === padPanRecognizer }) {
            return true
        }
        if pair.contains(where: { $0 === pinchRecognizer }) && pair.contains(where: { $0 === longPressRecognizer }) {
            return false
        }
        return false
    }

    /// 핀치와 한/두 손가락 끌기가 같이 움직이면 pan 을 핀치에 양보한다.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    /// v0.3.13 빌드 24 — 블루투스 마우스(간접 포인터) 클릭-드래그는 `pointerDragRecognizer` 만 즉시 받는다.
    /// `panRecognizer`·길게 누르기는 터치 없는 물리 휠 스크롤(scrollDriven)과 손가락 터치는 그대로 받되,
    /// 간접 포인터 클릭-드래그를 스크롤로 삼키지 않는다.
    /// (`panRecognizer.allowedTouchTypes` 를 `.direct` 로 막으면 터치 없는 휠 이벤트까지 못 받을 수 있어 delegate 로 구분한다.)
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let isPointer = touch.type == .indirectPointer
        if gestureRecognizer === pointerDragRecognizer {
            return isPointer
        }
        if gestureRecognizer === panRecognizer || gestureRecognizer === longPressRecognizer {
            return !isPointer
        }
        return true
    }

    func setFitMode(_ mode: VideoFitMode) {
        if fitMode == mode { return }
        fitMode = mode
        if !videoDetached {
            displayLayer.videoGravity = mode.gravity
            // v0.3.14 빌드 30 — 원본 비율↔가득 채우기·늘리기로 바뀔 때 영상 상자(안전 밴드↔화면 전체)도 다시 잡는다.
            layoutDisplayLayer()
            applyTransform()
        }
        positionCursorLayer()
    }

    func setVideoSize(_ size: CGSize) {
        if videoSize == size { return }
        videoSize = size
        positionCursorLayer()
    }

    // MARK: - 확대(핀치 줌) · 화면 변환

    func setZoom(scale: CGFloat, pan: CGPoint) {
        let clampedScale = min(maxZoom, max(1.0, scale))
        if abs(zoomScale - clampedScale) < 0.0005
            && abs(zoomPan.x - pan.x) < 0.05 && abs(zoomPan.y - pan.y) < 0.05 {
            return
        }
        zoomScale = clampedScale
        zoomPan = pan
        // v0.3.14 빌드 30 — 확대를 넘나들 때 상자가 밴드↔화면 전체로 바뀌므로 먼저 다시 배치한다.
        layoutDisplayLayer()
        applyTransform()
        doubleTapRecognizer?.isEnabled = !touchpadMode && zoomScale > 1.0001
    }

    private func applyZoom(_ scale: CGFloat, pan: CGPoint, publish: Bool) {
        let clampedScale = min(maxZoom, max(1.0, scale))
        zoomScale = clampedScale
        // videoBox() 가 이미 새 배율(확대 여부)을 보고 상자를 고르므로, 배율을 먼저 넣고 이동을 클램프한다.
        zoomPan = clampPan(pan, scale: clampedScale)
        layoutDisplayLayer()
        applyTransform()
        doubleTapRecognizer?.isEnabled = !touchpadMode && zoomScale > 1.0001
        if publish {
            session?.updateZoom(scale: zoomScale, pan: zoomPan)
        }
    }

    private func resetZoom(publish: Bool = true) {
        zoomScale = 1.0
        zoomPan = .zero
        layoutDisplayLayer()
        applyTransform()
        doubleTapRecognizer?.isEnabled = false
        if publish {
            session?.updateZoom(scale: 1.0, pan: .zero)
        }
    }

    private func applyTransform() {
        guard !videoDetached else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !isZoomedOrPanned {
            displayLayer.transform = CATransform3DIdentity
        } else {
            // v0.3.9 — `Translate` 를 먼저, `Scale` 을 나중에. 예전에는 순서가 거꾸로라 이동 거리에 배율이 곱해져
            // 확대 배율만큼(2~4배) 손가락보다 빠르게 미끄러졌다. 이제 화면 좌표 p' = 중심 + pan + 확대 × (p − 중심)
            // 으로 `clampPan`·`normalized`·`handlePinch` 의 계산과 같은 식이 된다.
            var transform = CATransform3DIdentity
            transform = CATransform3DTranslate(transform, zoomPan.x, zoomPan.y, 0)
            transform = CATransform3DScale(transform, zoomScale, zoomScale, 1)
            displayLayer.transform = transform
        }
        CATransaction.commit()
    }

    private func clampPan(_ pan: CGPoint, scale: CGFloat) -> CGPoint {
        let rect = contentRect()
        guard rect.width > 0, rect.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scaledWidth = rect.width * scale
        let scaledHeight = rect.height * scale
        let box = videoBox()
        var x = pan.x
        var y = pan.y
        if scaledWidth > box.width + 0.5 {
            let limit = (scaledWidth - box.width) / 2
            x = min(max(x, -limit), limit)
        } else {
            x = 0
        }
        if scaledHeight > box.height + 0.5 {
            let limit = (scaledHeight - box.height) / 2
            y = min(max(y, -limit), limit)
        } else {
            y = 0
        }
        return CGPoint(x: x, y: y)
    }

    // MARK: - 화면 비율 좌표(0~1)로 바꾸기

    private func contentRect() -> CGRect {
        let box = videoBox()
        guard box.width > 0, box.height > 0 else { return box }
        let size = (videoSize.width > 0 && videoSize.height > 0) ? videoSize : box.size
        if fitMode == .fill {
            // 늘리기 — 영상 비율을 무시하고 화면 전체에 꽉 채운다.
            return box
        }
        let scale = fitMode == .aspectFill
            ? max(box.width / size.width, box.height / size.height)
            : min(box.width / size.width, box.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
    }

    /// 화면에서 누른 점 → 영상 안 비율 좌표. 확대(핀치) 중이면 그 변환을 되돌려 정확히 계산한다.
    private func normalized(_ point: CGPoint) -> (Double, Double) {
        var p = point
        if isZoomedOrPanned {
            let box = videoBox()
            let center = CGPoint(x: box.midX, y: box.midY)
            p = CGPoint(x: center.x + (point.x - center.x - zoomPan.x) / max(1, zoomScale),
                        y: center.y + (point.y - center.y - zoomPan.y) / max(1, zoomScale))
        }
        let rect = contentRect()
        guard rect.width > 0, rect.height > 0 else { return (0.5, 0.5) }
        let nx = Double((p.x - rect.minX) / rect.width)
        let ny = Double((p.y - rect.minY) / rect.height)
        return (min(1.0, max(0.0, nx)), min(1.0, max(0.0, ny)))
    }

    /// v0.3.9 — 지금 화면에 보이는 영상(레터박스·확대·팬 반영)의 사각형. 이 바깥을 누르면 도구 사이드바를 접는다.
    private func visibleContentRect() -> CGRect {
        let rect = contentRect()
        if !isZoomedOrPanned { return rect }
        let box = videoBox()
        let center = CGPoint(x: box.midX, y: box.midY)
        let minX = center.x + zoomPan.x + (rect.minX - center.x) * zoomScale
        let minY = center.y + zoomPan.y + (rect.minY - center.y) * zoomScale
        return CGRect(x: minX, y: minY, width: rect.width * zoomScale, height: rect.height * zoomScale)
    }

    // MARK: - 이동 명령 쓰로틀(~30ms, 마지막 좌표는 반드시 보냄)

    private func queueMove(_ point: CGPoint) {
        pendingMove = point
        let now = Date()
        let elapsed = now.timeIntervalSince(lastMoveSent)
        if elapsed >= moveInterval {
            flushPendingMove()
        } else if pendingMoveWork == nil {
            let work = DispatchWorkItem { [weak self] in
                self?.pendingMoveWork = nil
                self?.flushPendingMove()
            }
            pendingMoveWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (moveInterval - elapsed), execute: work)
        }
    }

    private func flushPendingMove() {
        pendingMoveWork?.cancel()
        pendingMoveWork = nil
        guard let target = pendingMove, let session = session else { return }
        pendingMove = nil
        lastMoveSent = Date()
        // PC 가 조종을 허락하지 않았으면 이동 명령을 보내지 않는다.
        guard session.controlEnabled, session.pcState.controlAllowed else { return }
        session.pointerMove(x: Double(target.x), y: Double(target.y))
    }

    /// v0.3.14 빌드 29 — 클릭·드래그 직전에 아직 안 보낸 호버 이동(`pendingMove`)을 버리고,
    /// 이번 조작의 정확한 좌표를 PC 커서 위치로 먼저 반영한다(호버와 클릭 위치가 어긋나지 않게).
    private func preparePointerForCommand(x: Double, y: Double) {
        pendingMoveWork?.cancel()
        pendingMoveWork = nil
        pendingMove = nil
        lastMoveSent = Date()
        guard let session = session else { return }
        guard !session.uiLocked, session.controlEnabled, session.status.isConnected,
              session.pcState.controlAllowed else { return }
        session.pointerMove(x: x, y: y)
    }

    /// v0.3.14 빌드 29 — 호버를 끝낸다(마우스가 뷰 밖으로 나감 · 손가락 터치로 전환 · 잠금 · 패드 전환).
    /// 아직 안 보낸 마지막 호버 좌표는(`flush`) 잃지 않고 보낸 뒤 화살표를 내린다.
    private func endPointerHover(flush: Bool) {
        guard pointerHovering else { return }
        if flush {
            flushPendingMove()
        } else {
            pendingMoveWork?.cancel()
            pendingMoveWork = nil
            pendingMove = nil
        }
        pointerHovering = false
        positionCursorLayer()
    }

    // MARK: - v0.3.14 빌드 29 — 블루투스 마우스 호버

    /// 호버 이동: 화살표는 즉시(0ms 로컬) 그리고, PC 로는 `moveInterval`(30ms) 쓰로틀로 좌표(`move`)를 보낸다.
    /// 마우스 패드 모드에서는 가상 커서(패드)가 주인공이라 호버를 쓰지 않는다.
    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        guard let session = session else { return }
        switch recognizer.state {
        case .began, .changed:
            guard !touchpadMode, !locked else { return }
            let point = recognizer.location(in: self)
            let (nx, ny) = normalized(point)
            let normalizedPoint = CGPoint(x: nx, y: ny)
            pointerHovering = true
            session.cursorPoint = normalizedPoint
            session.noteUserInteraction()
            // 로컬 화살표는 바로, PC 좌표는 30ms 쓰로틀(`queueMove`).
            positionCursorLayer()
            queueMove(normalizedPoint)
        case .ended, .cancelled, .failed:
            // 마우스가 뷰 밖으로 나가면 화살표를 내린다.
            endPointerHover(flush: true)
        default:
            break
        }
    }

    /// v0.3.14 빌드 29 — PC 화면을 조작하면 오른쪽 도구상자(사이드바)만 자동으로 접는다.
    /// (위·아래 단축모음 바는 숨기지 않는다 — 인덕 님: "단축모음바는 숨기지머 그건 사용해야해".)
    private func collapseSidebarForPCInteraction() {
        session?.requestSidebarCollapse()
    }

    // MARK: - 직접 터치 제스처 → 조종 명령

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let session = session else { return }
        if Date().timeIntervalSince(lastDragEnd) < 0.35 { return }
        let point = recognizer.location(in: self)
        // v0.3.9 — 아이패드에서 도구 사이드바가 열려 있을 때:
        //  · PC 화면 바깥 레터박스 검은 여백을 탑했거나
        //  · 제어가 꺼져 있는 상태에서 화면을 탑했으면 → PC 클릭 대신 도구 사이드바를 접는다.
        //  · 제어가 켜져 있고 PC 화면 안쪽을 탑한 것은 기존처럼 PC 마우스 클릭으로 그대로 보낸다.
        let insideScreen = visibleContentRect().contains(point)
        if !insideScreen || !session.controlEnabled {
            session.requestSidebarCollapse()
            return
        }
        let (x, y) = normalized(point)
        let right = session.rightClickMode
        // v0.3.14 빌드 29 — PC 화면을 조작(클릭)하면 오른쪽 도구상자만 자동으로 접는다(단축모음 바는 그대로).
        collapseSidebarForPCInteraction()
        if session.controlEnabled {
            UIImpactFeedbackGenerator(style: right ? .medium : .light).impactOccurred()
        }
        // 호버와 클릭 좌표가 어긋나지 않게 클릭 좌표를 먼저 정확히 반영한다.
        preparePointerForCommand(x: x, y: y)
        session.click(x: x, y: y, right: right)
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        if zoomScale > 1.05 || zoomPan != .zero {
            resetZoom()
        }
    }

    /// v0.3.4 (#767) — 블루투스 마우스 오른쪽 단추(또는 트랙패드 secondary click).
    @objc private func handleSecondaryTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let session = session else { return }
        if Date().timeIntervalSince(lastDragEnd) < 0.35 { return }
        if session.controlEnabled {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        if touchpadMode {
            let point = session.cursorPoint
            collapseSidebarForPCInteraction()
            flushPendingMove()
            session.click(x: Double(point.x), y: Double(point.y), right: true)
        } else {
            let (x, y) = normalized(recognizer.location(in: self))
            collapseSidebarForPCInteraction()
            preparePointerForCommand(x: x, y: y)
            session.click(x: x, y: y, right: true)
        }
    }

    /// v0.3.12 빌드 22 — 블루투스 마우스 가운데(휠) 단추 → PC 휠 클릭.
    @objc private func handleTertiaryTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let session = session else { return }
        if Date().timeIntervalSince(lastDragEnd) < 0.35 { return }
        if session.controlEnabled {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        if touchpadMode {
            let point = session.cursorPoint
            collapseSidebarForPCInteraction()
            flushPendingMove()
            session.middleClick(x: Double(point.x), y: Double(point.y))
        } else {
            let (x, y) = normalized(recognizer.location(in: self))
            collapseSidebarForPCInteraction()
            preparePointerForCommand(x: x, y: y)
            session.middleClick(x: x, y: y)
        }
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard let session = session else { return }
        let point = recognizer.location(in: self)
        let (x, y) = normalized(point)
        switch recognizer.state {
        case .began:
            session.noteUserInteraction()
            if session.controlEnabled && session.pcState.controlAllowed {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                collapseSidebarForPCInteraction()
                preparePointerForCommand(x: x, y: y)
                session.dragDown(x: x, y: y)
            } else if !session.controlEnabled {
                session.showNotice("제어 모드를 켜면 눌러서 조종할 수 있어요.")
            } else {
                session.showNotice(session.controlHint())
            }
        case .changed:
            if session.controlEnabled {
                session.pointerMove(x: x, y: y)
            }
        case .ended, .cancelled, .failed:
            lastDragEnd = Date()
            if session.controlEnabled && session.pcState.controlAllowed {
                session.dragUp(x: x, y: y)
            }
        default:
            break
        }
    }

    /// v0.3.13 빌드 24 — 블루투스 마우스(또는 트랙패드) 왼쪽 단추 클릭-드래그.
    /// 예전에는 간접 포인터 드래그가 `panRecognizer` 로 들어가 휠 스크롤로 처리됐다(스크롤바를 잡고 끌면 반대로 움직임).
    /// 0.35초를 기다리지 않고 누른 채 끄는 즉시 PC 왼쪽 단추를 누른 채(dragDown) 좌표를 따라가고, 떼면 dragUp 을 보낸다.
    @objc private func handlePointerDrag(_ recognizer: UIPanGestureRecognizer) {
        guard let session = session else { return }
        let point = recognizer.location(in: self)
        let (x, y) = normalized(point)
        switch recognizer.state {
        case .began:
            session.noteUserInteraction()
            pointerDragging = false
            if session.controlEnabled && session.pcState.controlAllowed {
                pointerDragging = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                collapseSidebarForPCInteraction()
                preparePointerForCommand(x: x, y: y)
                session.dragDown(x: x, y: y)
            } else if !session.controlEnabled {
                session.showNotice("제어 모드를 켜면 눌러서 조종할 수 있어요.")
            } else {
                session.showNotice(session.controlHint())
            }
        case .changed:
            if pointerDragging {
                session.pointerMove(x: x, y: y)
            }
        case .ended, .cancelled, .failed:
            lastDragEnd = Date()
            if pointerDragging {
                pointerDragging = false
                session.dragUp(x: x, y: y)
            }
        default:
            break
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard session != nil else { return }
        let dragActive = longPressRecognizer.state == .began || longPressRecognizer.state == .changed
        // v0.3.4 (#1) — 핀치 중에는 pan 이 확대 화면을 밀지 않는다(핀치와 pan 이 같이 돌면 화면이 마구 움직였다).
        if pinching || Date().timeIntervalSince(lastPinchEnd) < 0.12 {
            recognizer.setTranslation(.zero, in: self)
            return
        }
        // 스크롤 이벤트(마우스 휠·트랙패드 스크롤)는 손가락이 없다 — numberOfTouches 가 0 이다.
        let scrollDriven = recognizer.numberOfTouches == 0
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: self)
            scrollAccumulator = .zero
        case .changed:
            if dragActive {
                // 길게 누른 뒤의 끌기 — 긴 누르기 핸들러가 좌표를 보낸다.
                return
            }
            if pinchRecognizer.state == .began || pinchRecognizer.state == .changed {
                // 핀치가 확대를 맡는다.
                return
            }
            if !scrollDriven && zoomScale > 1.0001 && recognizer.numberOfTouches >= 2 {
                // 확대 중 두 손가락 끌기 → 확대 화면 팬 이동.
                let translation = recognizer.translation(in: self)
                recognizer.setTranslation(.zero, in: self)
                let next = CGPoint(x: zoomPan.x + translation.x, y: zoomPan.y + translation.y)
                applyZoom(zoomScale, pan: next, publish: true)
            } else if scrollDriven {
                // v0.3.4 (#7) — 블루투스 마우스 휠·트랙패드 스크롤은 잘게(`fine`) 보낸다.
                // v0.3.13 — 1pt→3단위로 올려 촥촥 돌아가게.
                // v0.3.13 빌드 24 — 물리 마우스 휠은 이동량 부호가 손가락과 반대라 부호를 뒤집지 않는다(`invert: false`).
                let translation = recognizer.translation(in: self)
                recognizer.setTranslation(.zero, in: self)
                scrollWheel(delta: translation, threshold: WheelTuning.scrollThreshold,
                            scale: WheelTuning.scrollScale, fine: true, invert: false)
            } else {
                // 한 손가락 스와이프(또는 확대 전 두 손가락 끌기) → PC 휠 스크롤.
                let translation = recognizer.translation(in: self)
                recognizer.setTranslation(.zero, in: self)
                scrollWheel(delta: translation, threshold: WheelTuning.fingerThreshold,
                            scale: WheelTuning.fingerScale, fine: true)
            }
        case .ended, .cancelled, .failed:
            flushPendingMove()
            flushScrollRemainder()
        default:
            break
        }
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard !touchpadMode, let session = session else { return }
        session.noteUserInteraction()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        // v0.3.4 — 트랙패드 핀치(손가락 없음)는 가운데를 중심으로 확대한다. 손가락이 있으면 손가락 사이 중간점.
        let location = recognizer.numberOfTouches > 0 ? recognizer.location(in: self) : center
        switch recognizer.state {
        case .began:
            pinching = true
            pinchStartZoom = max(1, zoomScale)
            pinchStartPan = zoomPan
            panRecognizer.setTranslation(.zero, in: self)
        case .changed:
            let startZoom = max(1, pinchStartZoom)
            let newScale = min(maxZoom, max(1.0, pinchStartZoom * recognizer.scale))
            // 손가락 사이의 한 점이 그 자리에 그대로 있게 팬을 맞춘다.
            let qx = center.x + (location.x - center.x - pinchStartPan.x) / startZoom
            let qy = center.y + (location.y - center.y - pinchStartPan.y) / startZoom
            var px = location.x - center.x - (qx - center.x) * newScale
            var py = location.y - center.y - (qy - center.y) * newScale
            if newScale <= 1.0001 {
                px = 0
                py = 0
            }
            applyZoom(newScale, pan: CGPoint(x: px, y: py), publish: true)
        case .ended, .cancelled, .failed:
            pinching = false
            lastPinchEnd = Date()
            panRecognizer.setTranslation(.zero, in: self)
            if zoomScale < 1.05 {
                resetZoom()
            } else {
                // 마지막 팬을 다시 클램프해 둔다.
                applyZoom(zoomScale, pan: zoomPan, publish: true)
            }
        default:
            break
        }
    }

    // MARK: - 마우스 패드 제스처 → 조종 명령

    @objc private func handlePadPan(_ recognizer: UIPanGestureRecognizer) {
        guard let session = session else { return }
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: self)
            session.noteUserInteraction()
            collapseSidebarForPCInteraction()
            updatePadEffect(at: location, delta: .zero)
        case .changed:
            session.noteUserInteraction()
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            updatePadEffect(at: location, delta: translation)
            let rect = contentRect()
            guard rect.width > 0, rect.height > 0 else { break }
            let x = min(1, max(0, session.cursorPoint.x + translation.x * padGain / rect.width))
            let y = min(1, max(0, session.cursorPoint.y + translation.y * padGain / rect.height))
            session.cursorPoint = CGPoint(x: x, y: y)
            positionCursorLayer()
            queueMove(session.cursorPoint)
        case .ended, .cancelled, .failed:
            // 손을 뗀 마지막 좌표는 반드시 보낸다.
            fadePadEffect()
            flushPendingMove()
        default:
            break
        }
    }

    @objc private func handlePadLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard let session = session else { return }
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            session.noteUserInteraction()
            if session.controlEnabled && session.pcState.controlAllowed {
                padDragging = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                let point = session.cursorPoint
                collapseSidebarForPCInteraction()
                flushPendingMove()
                session.dragDown(x: Double(point.x), y: Double(point.y))
                updatePadEffect(at: location, delta: .zero)
            } else if !session.controlEnabled {
                session.showNotice("제어 모드를 켜면 눌러서 조종할 수 있어요.")
            } else {
                session.showNotice(session.controlHint())
            }
        case .changed:
            break
        case .ended, .cancelled, .failed:
            lastDragEnd = Date()
            if padDragging {
                padDragging = false
                let point = session.cursorPoint
                session.dragUp(x: Double(point.x), y: Double(point.y))
            }
            if padPanRecognizer.state == .possible || padPanRecognizer.state == .ended || padPanRecognizer.state == .cancelled {
                fadePadEffect()
            }
        default:
            break
        }
    }

    @objc private func handlePadTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let session = session else { return }
        if Date().timeIntervalSince(lastDragEnd) < 0.4 { return }
        if session.controlEnabled {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        let point = session.cursorPoint
        collapseSidebarForPCInteraction()
        flushPendingMove()
        session.click(x: Double(point.x), y: Double(point.y), right: false)
    }

    @objc private func handlePadTwoFingerTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let session = session else { return }
        if session.controlEnabled {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        let point = session.cursorPoint
        collapseSidebarForPCInteraction()
        flushPendingMove()
        session.click(x: Double(point.x), y: Double(point.y), right: true)
    }

    @objc private func handlePadTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        guard let session = session else { return }
        session.noteUserInteraction()
        let scrollDriven = recognizer.numberOfTouches == 0
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: self)
            scrollAccumulator = .zero
        case .changed:
            if scrollDriven {
                // v0.3.13 빌드 24 — 물리 마우스 휠은 부호를 뒤집지 않는다(`invert: false`).
                scrollWheel(delta: recognizer.translation(in: self), threshold: WheelTuning.scrollThreshold,
                            scale: WheelTuning.scrollScale, fine: true, invert: false)
            } else {
                scrollWheel(delta: recognizer.translation(in: self), threshold: WheelTuning.padTwoFingerThreshold,
                            scale: WheelTuning.padTwoFingerScale, fine: true)
            }
            recognizer.setTranslation(.zero, in: self)
        case .ended, .cancelled, .failed:
            flushScrollRemainder()
        default:
            break
        }
    }

    /// 두 손가락(또는 직접 터치 한 손가락) 끌기 → 휠 스크롤(위로 밀면 아래로 스크롤).
    /// v0.3.13 빌드 24 — `invert`: 손가락 터치 스와이프(자연 스크롤)는 `true`(`-delta`), 블루투스 마우스 휠은 `false`(`+delta`).
    /// PC `control.py` `wheel()` 은 받은 `dy` 가 양수면 아래로 스크롤한다(브라우저 `deltaY` 규약 · 윈도우 휠은 `-steps`).
    /// 물리 휠은 `UIPanGestureRecognizer` 이동량의 부호가 손가락과 반대라 부호를 뒤집지 않고 그대로 보내야 방향이 맞는다.
    private func scrollWheel(delta: CGPoint, threshold: CGFloat, scale: Double, fine: Bool = false, invert: Bool = true) {
        guard let session = session else { return }
        session.noteUserInteraction()
        scrollInvert = invert
        scrollScaleUsed = scale
        scrollAccumulator.x += delta.x
        scrollAccumulator.y += delta.y
        guard abs(scrollAccumulator.y) >= threshold || abs(scrollAccumulator.x) >= threshold else { return }
        // 12ms 안에 겹쳐 들어온 이동은 다음 차례에 모아 보낸다(쌓아 두므로 이동을 잃지 않는다).
        let now = CACurrentMediaTime()
        if now - lastWheelSentAt < WheelTuning.minInterval, lastWheelSentAt > 0 { return }
        lastWheelSentAt = now
        let direction: Double = invert ? -1 : 1
        let dy = max(-WheelTuning.maxUnits, min(WheelTuning.maxUnits, Double(scrollAccumulator.y) * scale * direction))
        let dx = max(-WheelTuning.maxUnits, min(WheelTuning.maxUnits, Double(scrollAccumulator.x) * scale * direction))
        // v0.3.14 빌드 29 — 휠을 굴릴 자리도 호버의 마지막 좌표와 어긋나지 않게 먼저 보내고, PC 화면 조작이니 도구상자를 접는다.
        flushPendingMove()
        collapseSidebarForPCInteraction()
        session.wheel(dx: dx, dy: dy, fine: fine)
        scrollAccumulator = .zero
    }

    /// v0.3.13 — 손을 뗐을 때 기준(threshold)에 못 미쳐 남은 이동량을 버리지 않고 보낸다.
    private func flushScrollRemainder() {
        guard let session = session else { return }
        let dxRaw = scrollAccumulator.x
        let dyRaw = scrollAccumulator.y
        scrollAccumulator = .zero
        guard abs(dxRaw) > 0.01 || abs(dyRaw) > 0.01 else { return }
        guard session.controlEnabled, session.status.isConnected, session.pcState.controlAllowed else { return }
        let scale = scrollScaleUsed
        let direction: Double = scrollInvert ? -1 : 1
        let dy = max(-WheelTuning.maxUnits, min(WheelTuning.maxUnits, Double(dyRaw) * scale * direction))
        let dx = max(-WheelTuning.maxUnits, min(WheelTuning.maxUnits, Double(dxRaw) * scale * direction))
        if abs(dy) < 1 && abs(dx) < 1 { return }
        session.wheel(dx: dx, dy: dy, fine: true)
    }
}
