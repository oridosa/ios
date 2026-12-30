import SwiftUI
import AVFoundation
import Vision
import ImageIO
import UIKit

/// 카메라로 PC 덕캐스트의 QR 코드를 찍는 전체 화면.
/// `onCode` 는 QR 문자열을 받아 처리했으면 nil, 덕캐스트 주소가 아니면 안내 문구를 돌려준다.
struct QRScannerScreen: View {
    let onCode: (String) -> String?
    let onClose: () -> Void

    @State private var message: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            QRCameraView { code in
                if let error = onCode(code) {
                    DispatchQueue.main.async { message = error }
                    return false
                }
                return true
            }
            .ignoresSafeArea()

            RoundedRectangle(cornerRadius: 26)
                .stroke(Color.white.opacity(0.9), lineWidth: 3)
                .frame(width: 250, height: 250)

            VStack(spacing: 0) {
                HStack {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                VStack(spacing: 8) {
                    Text("PC 덕캐스트 화면에 뜬 QR 코드를 비춰 주세요")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if let message = message {
                        Text(message)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.yellow)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 44)
            }
        }
    }
}

struct QRCameraView: UIViewControllerRepresentable {
    let onCode: (String) -> Bool

    func makeUIViewController(context: Context) -> QRCameraViewController {
        let controller = QRCameraViewController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ uiViewController: QRCameraViewController, context: Context) {
        uiViewController.onCode = onCode
    }
}

/// v0.3.0 — `AVCaptureMetadataOutput` 대신 `Vision`(`VNDetectBarcodesRequest`) + `AVCaptureVideoDataOutput`.
/// 기본 카메라처럼 모니터에 뜬 QR 도 0.1초 안팎에 바로 잡히게 프레임마다 Vision 으로 읽는다.
final class QRCameraViewController: UIViewController, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onCode: ((String) -> Bool)?

    private let captureSession = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "duckcast.qr.session")
    private let videoQueue = DispatchQueue(label: "duckcast.qr.video", qos: .userInteractive)
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var configured = false
    private var isDetecting = false
    private var lastValue = ""
    private var lastReportDate = Date.distantPast
    /// Vision 에 넘길 이미지 방향(메인에서 갱신, videoQueue 에서 읽는다).
    private let orientationLock = NSLock()
    private var storedVisionOrientation: CGImagePropertyOrientation = .right
    private var visionOrientation: CGImagePropertyOrientation {
        orientationLock.lock()
        defer { orientationLock.unlock() }
        return storedVisionOrientation
    }
    private func setVisionOrientation(_ orientation: CGImagePropertyOrientation) {
        orientationLock.lock()
        storedVisionOrientation = orientation
        orientationLock.unlock()
    }
    /// v0.3.6 (#807-6) — 가로↔반대 가로 회전은 화면 크기가 같아 viewWillTransition 이 오지 않는다.
    /// 기기 방향 알림을 받아 다시 맞추기 위한 구독.
    private var orientationObserver: NSObjectProtocol?
    private let statusLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        statusLabel.textColor = .white
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.font = .systemFont(ofSize: 15, weight: .medium)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
        updateVideoOrientation()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // 회전 중간에 잡으면 아직 옛 방향일 수 있어서, 즉시 한 번 + 회전이 끝난 뒤 한 번 더 맞춘다.
        scheduleOrientationUpdate()
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self = self else { return }
            self.previewLayer?.frame = self.view.bounds
            self.updateVideoOrientation()
        }
    }

    private func scheduleOrientationUpdate() {
        DispatchQueue.main.async { [weak self] in self?.updateVideoOrientation() }
        // 기기에 따라 창 방향이 조금 늦게 바뀌므로 한 번 더 맞춘다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.updateVideoOrientation() }
    }

    private var currentInterfaceOrientation: UIInterfaceOrientation {
        view.window?.windowScene?.interfaceOrientation ?? .portrait
    }

    /// 미리보기 레이어 방향(화면 방향에 맞춘다 — v0.3.6 #807-6: interfaceOrientation 이름 그대로 넣는다).
    /// 전에는 가로에서 좌우를 바꿔 넣어 아이패드 가로에서 180° 뒤집혔다.
    private func updateVideoOrientation() {
        let orientation = currentInterfaceOrientation
        if let connection = previewLayer?.connection, connection.isVideoOrientationSupported {
            switch orientation {
            case .landscapeLeft:
                connection.videoOrientation = .landscapeLeft
            case .landscapeRight:
                connection.videoOrientation = .landscapeRight
            case .portraitUpsideDown:
                connection.videoOrientation = .portraitUpsideDown
            default:
                connection.videoOrientation = .portrait
            }
        }
        // 뒤 카메라의 원본 버퍼는 가로 기준이다 — 화면 방향에 맞춰 Vision 이미지 방향을 정한다.
        // v0.3.6 (#807-6) — .landscapeRight → .up, .landscapeLeft → .down.
        switch orientation {
        case .portrait:
            setVisionOrientation(.right)
        case .portraitUpsideDown:
            setVisionOrientation(.left)
        case .landscapeLeft:
            setVisionOrientation(.down)
        case .landscapeRight:
            setVisionOrientation(.up)
        @unknown default:
            setVisionOrientation(.right)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // v0.3.6 (#807-6) — 가로↔반대 가로 회전은 화면 크기가 같아 viewWillTransition 이 오지 않는다.
        // 기기 방향 알림으로도 다시 맞춘다(창의 interfaceOrientation 을 다시 읽어 계산).
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        if orientationObserver == nil {
            orientationObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleOrientationUpdate()
            }
        }
        scheduleOrientationUpdate()
        checkPermissionAndConfigure()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let observer = orientationObserver {
            NotificationCenter.default.removeObserver(observer)
            orientationObserver = nil
        }
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        sessionQueue.async { [captureSession] in
            if captureSession.isRunning {
                captureSession.stopRunning()
            }
        }
    }

    private func checkPermissionAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureIfNeeded()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.configureIfNeeded()
                    } else {
                        self?.statusLabel.text = "카메라 권한이 없어 QR을 찍을 수 없어요.\n설정 앱 > DuckCast에서 카메라를 허용해 주세요."
                    }
                }
            }
        default:
            statusLabel.text = "카메라 권한이 없어 QR을 찍을 수 없어요.\n설정 앱 > DuckCast에서 카메라를 허용해 주세요."
        }
    }

    private func configureIfNeeded() {
        if configured {
            sessionQueue.async { [weak self] in
                guard let self = self else { return }
                if !self.captureSession.isRunning {
                    self.captureSession.startRunning()
                }
                self.scheduleOrientationUpdate()
            }
            return
        }
        configured = true
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.captureSession.beginConfiguration()
            if self.captureSession.canSetSessionPreset(.hd1280x720) {
                self.captureSession.sessionPreset = .hd1280x720
            } else if self.captureSession.canSetSessionPreset(.high) {
                self.captureSession.sessionPreset = .high
            }
            if self.captureSession.inputs.isEmpty {
                let backCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(for: .video)
                if let device = backCamera {
                    if device.isFocusModeSupported(.continuousAutoFocus) {
                        try? device.lockForConfiguration()
                        device.focusMode = .continuousAutoFocus
                        device.unlockForConfiguration()
                    }
                    if let input = try? AVCaptureDeviceInput(device: device),
                       self.captureSession.canAddInput(input) {
                        self.captureSession.addInput(input)
                    }
                }
            }
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            if self.captureSession.canAddOutput(output) {
                self.captureSession.addOutput(output)
                output.setSampleBufferDelegate(self, queue: self.videoQueue)
            }
            self.videoOutput = output
            self.captureSession.commitConfiguration()
            // 세션 구성이 끝나야 미리보기 연결(previewLayer.connection)이 생긴다.
            self.scheduleOrientationUpdate()
            if !self.captureSession.isRunning {
                self.captureSession.startRunning()
            }
            self.scheduleOrientationUpdate()
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate (videoQueue)

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        if isDetecting { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        isDetecting = true
        let orientation = visionOrientation

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        var found: String?
        do {
            try handler.perform([request])
            if let results = request.results {
                for observation in results {
                    if let value = observation.payloadStringValue, !value.isEmpty {
                        found = value
                        break
                    }
                }
            }
        } catch {
            // 한 프레임을 못 읽는 것은 그냥 넘어간다.
        }
        isDetecting = false

        guard let value = found else { return }
        DispatchQueue.main.async { [weak self] in
            self?.report(value)
        }
    }

    /// 메인 스레드 — 같은 QR 을 2초 안에 또 읽어도 한 번만 넘긴다.
    private func report(_ value: String) {
        let now = Date()
        if value == lastValue && now.timeIntervalSince(lastReportDate) < 2.0 {
            return
        }
        lastValue = value
        lastReportDate = now
        if onCode?(value) == true {
            sessionQueue.async { [captureSession] in
                if captureSession.isRunning {
                    captureSession.stopRunning()
                }
            }
        }
    }
}
