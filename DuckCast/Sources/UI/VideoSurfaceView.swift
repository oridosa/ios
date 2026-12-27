import SwiftUI
import UIKit
import AVFoundation
import CoreMedia

/// 네이티브 영상 표면(AVSampleBufferDisplayLayer) + 손가락 제스처를 PC 마우스로 바꿔 보낸다.
/// - 기본(직접 터치): 화면을 누른 자리를 그대로 PC 좌표로 보낸다.
/// - 마우스 패드 모드: 앱이 가상 커서(0~1)를 들고 상대 이동·탭 클릭·두 손가락 우클릭·두 손가락 휠 스크롤로 조종한다.
struct VideoSurfaceView: UIViewRepresentable {
    @ObservedObject var session: DuckCastSession

    func makeUIView(context: Context) -> PlayerSurfaceView {
        PlayerSurfaceView(session: session)
    }

    func updateUIView(_ uiView: PlayerSurfaceView, context: Context) {
        uiView.session = session
        uiView.setFitFill(session.fitFill)
        uiView.setVideoSize(session.videoSize)
        uiView.setTouchpad(session.touchpadMode)
        uiView.refreshCursor()
    }
}

final class PlayerSurfaceView: UIView {
    weak var session: DuckCastSession?
    private let displayLayer: AVSampleBufferDisplayLayer
    private var fitFill = false
    private var videoSize: CGSize = .zero
    private var touchpadMode = false

    // 직접 터치 모드 제스처
    private var tapRecognizer: UITapGestureRecognizer!
    private var longPressRecognizer: UILongPressGestureRecognizer!
    private var panRecognizer: UIPanGestureRecognizer!
    // 마우스 패드 모드 제스처
    private var padPanRecognizer: UIPanGestureRecognizer!
    private var padTapRecognizer: UITapGestureRecognizer!
    private var padTwoFingerTapRecognizer: UITapGestureRecognizer!
    private var padTwoFingerPanRecognizer: UIPanGestureRecognizer!

    // 이동 명령 쓰로틀(약 30ms) — 손을 뗀 마지막 좌표는 버리지 않고 반드시 보낸다.
    private var pendingMove: CGPoint?
    private var pendingMoveWork: DispatchWorkItem?
    private var lastMoveSent = Date.distantPast
    private let moveInterval: TimeInterval = 0.03
    /// 마우스 패드 감도 — 화면 폭만큼 밀면 커서가 그 1.5배쯤 움직인다.
    private let padGain: CGFloat = 1.5
    private var scrollAccumulator = CGPoint.zero

    // 가상 커서 포인터(앱이 직접 그린다 — 창 보내기 화면에는 PC 마우스 커서가 안 보이므로)
    private let cursorLayer = CAShapeLayer()
    private let cursorSize = CGSize(width: 24, height: 36)

    init(session: DuckCastSession) {
        self.session = session
        self.displayLayer = session.player.displayLayer
        super.init(frame: .zero)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        displayLayer.videoGravity = .resizeAspect
        layer.addSublayer(displayLayer)
        setupCursorLayer()
        setupGestures()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
        positionCursorLayer()
    }

    // MARK: - 가상 커서 그리기

    private func setupCursorLayer() {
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

    private func positionCursorLayer() {
        guard touchpadMode, let session = session else { return }
        let rect = contentRect()
        guard rect.width > 0, rect.height > 0 else { return }
        let point = session.cursorPoint
        let anchor = CGPoint(x: rect.minX + point.x * rect.width,
                             y: rect.minY + point.y * rect.height)
        // 화면 가장자리에서도 포인터가 다 보이게만 살짝 안쪽으로 붙인다(PC 로 보내는 좌표는 그대로).
        let maxX = max(bounds.minX, bounds.maxX - cursorSize.width)
        let maxY = max(bounds.minY, bounds.maxY - cursorSize.height)
        let x = min(max(anchor.x, bounds.minX), maxX)
        let y = min(max(anchor.y, bounds.minY), maxY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursorLayer.frame = CGRect(origin: CGPoint(x: x, y: y), size: cursorSize)
        CATransaction.commit()
    }

    /// 바깥(영상 크기·꽉 채우기 변화)에서 커서 위치를 다시 잡아 달라고 부른다.
    func refreshCursor() {
        positionCursorLayer()
    }

    // MARK: - 모드 전환

    func setTouchpad(_ on: Bool) {
        guard touchpadMode != on else { return }
        if touchpadMode {
            // 마우스 패드에서 화면 직접 터치로 바꾸기 전에 밀려 있던 마지막 좌표를 보낸다.
            flushPendingMove()
        }
        cancelActiveGestures()
        touchpadMode = on
        tapRecognizer.isEnabled = !on
        longPressRecognizer.isEnabled = !on
        panRecognizer.isEnabled = !on
        padPanRecognizer.isEnabled = on
        padTapRecognizer.isEnabled = on
        padTwoFingerTapRecognizer.isEnabled = on
        padTwoFingerPanRecognizer.isEnabled = on
        cursorLayer.isHidden = !on
        if on {
            positionCursorLayer()
        }
    }

    private func cancelActiveGestures() {
        let all: [UIGestureRecognizer] = [tapRecognizer!, longPressRecognizer!, panRecognizer!,
                                          padPanRecognizer!, padTapRecognizer!,
                                          padTwoFingerTapRecognizer!, padTwoFingerPanRecognizer!]
        for recognizer in all where recognizer.state == .began || recognizer.state == .changed {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
    }

    // MARK: - 제스처 준비

    private func setupGestures() {
        tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapRecognizer.numberOfTapsRequired = 1
        tapRecognizer.numberOfTouchesRequired = 1

        longPressRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPressRecognizer.minimumPressDuration = 0.4
        longPressRecognizer.allowableMovement = 10000

        panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panRecognizer.minimumNumberOfTouches = 1
        panRecognizer.maximumNumberOfTouches = 2

        padPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePadPan(_:)))
        padPanRecognizer.minimumNumberOfTouches = 1
        padPanRecognizer.maximumNumberOfTouches = 1

        padTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handlePadTap(_:)))
        padTapRecognizer.numberOfTapsRequired = 1
        padTapRecognizer.numberOfTouchesRequired = 1

        padTwoFingerPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePadTwoFingerPan(_:)))
        padTwoFingerPanRecognizer.minimumNumberOfTouches = 2
        padTwoFingerPanRecognizer.maximumNumberOfTouches = 2

        padTwoFingerTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handlePadTwoFingerTap(_:)))
        padTwoFingerTapRecognizer.numberOfTapsRequired = 1
        padTwoFingerTapRecognizer.numberOfTouchesRequired = 2
        padTwoFingerTapRecognizer.require(toFail: padTwoFingerPanRecognizer)

        let directRecognizers: [UIGestureRecognizer] = [tapRecognizer, longPressRecognizer, panRecognizer]
        for recognizer in directRecognizers {
            recognizer.cancelsTouchesInView = false
            addGestureRecognizer(recognizer)
        }
        let padRecognizers: [UIGestureRecognizer] = [padPanRecognizer, padTapRecognizer,
                                                      padTwoFingerTapRecognizer, padTwoFingerPanRecognizer]
        for recognizer in padRecognizers {
            recognizer.cancelsTouchesInView = false
            recognizer.isEnabled = false
            addGestureRecognizer(recognizer)
        }
    }

    func setFitFill(_ fill: Bool) {
        if fitFill == fill { return }
        fitFill = fill
        displayLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        positionCursorLayer()
    }

    func setVideoSize(_ size: CGSize) {
        if videoSize == size { return }
        videoSize = size
        positionCursorLayer()
    }

    // MARK: - 화면 비율 좌표(0~1)로 바꾸기

    private func contentRect() -> CGRect {
        let boundsSize = bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0 else { return bounds }
        let size = (videoSize.width > 0 && videoSize.height > 0) ? videoSize : boundsSize
        let scale = fitFill
            ? max(boundsSize.width / size.width, boundsSize.height / size.height)
            : min(boundsSize.width / size.width, boundsSize.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }

    private func normalized(_ point: CGPoint) -> (Double, Double) {
        let rect = contentRect()
        guard rect.width > 0, rect.height > 0 else { return (0.5, 0.5) }
        let nx = Double((point.x - rect.minX) / rect.width)
        let ny = Double((point.y - rect.minY) / rect.height)
        return (min(1.0, max(0.0, nx)), min(1.0, max(0.0, ny)))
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

    // MARK: - 직접 터치 제스처 → 조종 명령

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let session = session else { return }
        let (x, y) = normalized(recognizer.location(in: self))
        let right = session.rightClickMode
        if session.controlEnabled {
            UIImpactFeedbackGenerator(style: right ? .medium : .light).impactOccurred()
        }
        session.click(x: x, y: y, right: right)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard let session = session else { return }
        let point = recognizer.location(in: self)
        let (x, y) = normalized(point)
        switch recognizer.state {
        case .began:
            if session.controlEnabled && session.pcState.controlAllowed {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                session.dragDown(x: x, y: y)
            } else if !session.controlEnabled {
                session.showNotice("제어 모드를 켜면 눌러서 조종할 수 있어요.")
            } else {
                session.showNotice("PC 덕캐스트 앱에서 'TV에서 이 PC 조종'을 켜 주세요.")
            }
        case .changed:
            if session.controlEnabled {
                session.pointerMove(x: x, y: y)
            }
        case .ended, .cancelled, .failed:
            if session.controlEnabled {
                session.dragUp(x: x, y: y)
            }
        default:
            break
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard session != nil else { return }
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: self)
            scrollAccumulator = .zero
        case .changed:
            if recognizer.numberOfTouches >= 2 {
                scrollWheel(delta: recognizer.translation(in: self), threshold: 24, scale: 5.0)
                recognizer.setTranslation(.zero, in: self)
            } else {
                let (x, y) = normalized(point)
                queueMove(CGPoint(x: x, y: y))
            }
        case .ended, .cancelled, .failed:
            // 한 손가락으로 끌던 마지막 좌표가 쓰로틀에 밀려 있으면 보낸다.
            flushPendingMove()
        default:
            break
        }
    }

    // MARK: - 마우스 패드 제스처 → 조종 명령

    @objc private func handlePadPan(_ recognizer: UIPanGestureRecognizer) {
        guard let session = session else { return }
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: self)
        case .changed:
            let translation = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            let rect = contentRect()
            guard rect.width > 0, rect.height > 0 else { break }
            let x = min(1, max(0, session.cursorPoint.x + translation.x * padGain / rect.width))
            let y = min(1, max(0, session.cursorPoint.y + translation.y * padGain / rect.height))
            session.cursorPoint = CGPoint(x: x, y: y)
            positionCursorLayer()
            queueMove(session.cursorPoint)
        case .ended, .cancelled, .failed:
            // 손을 뗀 마지막 좌표는 반드시 보낸다.
            flushPendingMove()
        default:
            break
        }
    }

    @objc private func handlePadTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let session = session else { return }
        if session.controlEnabled {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        let point = session.cursorPoint
        session.click(x: Double(point.x), y: Double(point.y), right: false)
    }

    @objc private func handlePadTwoFingerTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let session = session else { return }
        if session.controlEnabled {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        let point = session.cursorPoint
        session.click(x: Double(point.x), y: Double(point.y), right: true)
    }

    @objc private func handlePadTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        guard session != nil else { return }
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: self)
            scrollAccumulator = .zero
        case .changed:
            scrollWheel(delta: recognizer.translation(in: self), threshold: 20, scale: 5.0)
            recognizer.setTranslation(.zero, in: self)
        default:
            break
        }
    }

    /// 두 손가락 끌기 → 휠 스크롤(위로 밀면 위로). `delta` 는 방금 움직인 만큼.
    private func scrollWheel(delta: CGPoint, threshold: CGFloat, scale: Double) {
        guard let session = session else { return }
        scrollAccumulator.x += delta.x
        scrollAccumulator.y += delta.y
        if abs(scrollAccumulator.y) >= threshold || abs(scrollAccumulator.x) >= threshold {
            let dy = Double(-scrollAccumulator.y) * scale
            let dx = Double(-scrollAccumulator.x) * scale
            session.wheel(dx: dx, dy: dy)
            scrollAccumulator = .zero
        }
    }
}
