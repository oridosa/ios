import SwiftUI
import UIKit
import AVFoundation
import CoreMedia

/// 네이티브 영상 표면(AVSampleBufferDisplayLayer) + 손가락 제스처를 PC 마우스로 바꿔 보낸다.
struct VideoSurfaceView: UIViewRepresentable {
    @ObservedObject var session: DuckCastSession

    func makeUIView(context: Context) -> PlayerSurfaceView {
        PlayerSurfaceView(session: session)
    }

    func updateUIView(_ uiView: PlayerSurfaceView, context: Context) {
        uiView.session = session
        uiView.setFitFill(session.fitFill)
        uiView.setVideoSize(session.videoSize)
    }
}

final class PlayerSurfaceView: UIView {
    weak var session: DuckCastSession?
    private let displayLayer: AVSampleBufferDisplayLayer
    private var fitFill = false
    private var videoSize: CGSize = .zero

    private var tapRecognizer: UITapGestureRecognizer!
    private var longPressRecognizer: UILongPressGestureRecognizer!
    private var panRecognizer: UIPanGestureRecognizer!
    private var lastMoveSent = Date.distantPast
    private var scrollAccumulator = CGPoint.zero

    init(session: DuckCastSession) {
        self.session = session
        self.displayLayer = session.player.displayLayer
        super.init(frame: .zero)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        displayLayer.videoGravity = .resizeAspect
        layer.addSublayer(displayLayer)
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
    }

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

        for recognizer in [tapRecognizer!, longPressRecognizer!, panRecognizer!] {
            recognizer.cancelsTouchesInView = false
            addGestureRecognizer(recognizer)
        }
    }

    func setFitFill(_ fill: Bool) {
        if fitFill == fill { return }
        fitFill = fill
        displayLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    func setVideoSize(_ size: CGSize) {
        videoSize = size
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

    // MARK: - 제스처 → 조종 명령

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
        guard let session = session else { return }
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: self)
            scrollAccumulator = .zero
        case .changed:
            if recognizer.numberOfTouches >= 2 {
                let translation = recognizer.translation(in: self)
                recognizer.setTranslation(.zero, in: self)
                scrollAccumulator.x += translation.x
                scrollAccumulator.y += translation.y
                let threshold: CGFloat = 24
                if abs(scrollAccumulator.y) >= threshold || abs(scrollAccumulator.x) >= threshold {
                    let dy = Double(-scrollAccumulator.y) * 5.0
                    let dx = Double(-scrollAccumulator.x) * 5.0
                    session.wheel(dx: dx, dy: dy)
                    scrollAccumulator = .zero
                }
            } else {
                let now = Date()
                if now.timeIntervalSince(lastMoveSent) >= 0.03 {
                    lastMoveSent = now
                    let (x, y) = normalized(point)
                    session.pointerMove(x: x, y: y)
                }
            }
        default:
            break
        }
    }
}
