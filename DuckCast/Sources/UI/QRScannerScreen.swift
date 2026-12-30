import SwiftUI
import AVFoundation
import Vision
import ImageIO
import UIKit

/// 카메라로 PC 덕캐스트(또는 파일 주고받기)의 QR 코드를 찍는 전체 화면.
///
/// v0.3.7 — `onCode` 가 async 로 바뀌었다(파일 주고받기 QR 은 인증서 고정 + 로그인까지 끝나야 연결된다).
/// - QR을 읽으면 카메라를 멈추지 않고 화면 위에 "연결하는 중…" 을 띄운 뒤 `onCode` 를 기다린다.
/// - 성공(`nil`)일 때만 `onClose()` 로 스캐너를 닫는다.
/// - 실패(안내 문구)면 스캐너 위에 그 문구를 보여 주고, 잠시 뒤(또는 문구를 탭하면) 다시 스캔할 수 있게 카메라를 깨운다.
struct QRScannerScreen: View {
    /// QR 문자열을 받아 처리한다. 성공이면 nil(스캐너 닫기), 실패·무시면 보여 줄 안내 문구.
    let onCode: (String) async -> String?
    let onClose: () -> Void

    @State private var message: String?
    @State private var busy = false
    /// 처리 중·실패 직후에는 카메라가 같은 QR 을 다시 잡지 않게 잠시 멈춘다.
    @State private var paused = false
    /// 카메라 다시 깨우기 세대 번호 — 바뀔 때마다 같은 QR 도 다시 잡도록 감지를 초기화한다.
    @State private var cameraGeneration = 0
    /// 예약한 자동 재개를 무르기 위한 번호.
    @State private var resumeToken = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            QRCameraView(paused: paused, generation: cameraGeneration) { code in
                handle(code)
                return false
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

                VStack(spacing: 10) {
                    if busy {
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(.white)
                            Text("연결하는 중… 잠깐만 기다려 주세요")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                    }

                    Text("PC 덕캐스트 화면에 뜬 QR 코드를 비춰 주세요")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)

                    if let message = message, !busy {
                        Button {
                            resumeScanning()
                        } label: {
                            VStack(spacing: 4) {
                                Text(message)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.yellow)
                                    .multilineTextAlignment(.center)
                                Text("탭하면 다시 찍어요")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.7)))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 24)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 44)
            }
        }
    }

    /// QR 을 읽었다 — 연결(로그인)이 끝날 때까지 카메라를 멈춰 두고 결과를 기다린다.
    private func handle(_ code: String) {
        guard !busy else { return }
        busy = true
        paused = true
        message = nil
        resumeToken += 1
        let token = resumeToken
        Task { @MainActor in
            let error = await onCode(code)
            // 그사이 화면이 닫혔거나 다른 시도가 시작됐으면 버린다.
            guard token == resumeToken else { return }
            busy = false
            if let error = error {
                // v0.3.7 — 연결 실패: 스캐너 위에 까닭을 보여 주고 잠시 뒤 다시 스캔할 수 있게 복귀한다.
                message = error
                scheduleAutoResume(token: token)
            } else {
                // 성공했을 때만 스캐너를 닫는다.
                onClose()
            }
        }
    }

    /// 실패 뒤 일정 시간이 지나면 저절로 다시 스캔할 수 있게 카메라를 깨운다(안내 문구는 사용자가 다시 찍을 때까지 남긴다).
    private func scheduleAutoResume(token: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            guard token == resumeToken, !busy else { return }
            resumeScanning()
        }
    }

    /// 카메라를 다시 깨운다 — 세대 번호를 올려 같은 QR 도 바로 다시 잡게 한다.
    private func resumeScanning() {
        guard !busy else { return }
        resumeToken += 1
        cameraGeneration += 1
        paused = false
    }
}

struct QRCameraView: UIViewControllerRepresentable {
    var paused: Bool = false
    var generation: Int = 0
    let onCode: (String) -> Bool

    func makeUIViewController(context: Context) -> QRCameraViewController {
        let controller = QRCameraViewController()
        controller.onCode = onCode
        controller.setPaused(paused, generation: generation)
        return controller
    }

    func updateUIViewController(_ uiViewController: QRCameraViewController, context: Context) {
        uiViewController.onCode = onCode
        uiViewController.setPaused(paused, generation: generation)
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
    /// v0.3.7 — 연결을 시도하는 동안 카메라가 같은 QR 을 다시 잡지 않게 잠시 멈춘다.
    /// (메인에서 쓰고 videoQueue 에서 읽는다)
    private let pausedLock = NSLock()
    private var storedPaused = false
    private var isPaused: Bool {
        pausedLock.lock()
        defer { pausedLock.unlock() }
        return storedPaused
    }
    /// v0.3.7 — 다시 깨울 때(세대 번호가 바뀔 때) 같은 QR 도 바로 다시 잡게 감지를 초기화한다.
    private var lastGeneration = 0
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

    /// v0.3.7 — 잠시 멈춤/다시 깨우기. 세대 번호가 바뀌면 같은 QR 도 다시 잡도록 초기화하고 세션을 깨운다.
    func setPaused(_ paused: Bool, generation: Int) {
        pausedLock.lock()
        storedPaused = paused
        pausedLock.unlock()
        if generation != lastGeneration {
            lastGeneration = generation
            lastValue = ""
            lastReportDate = .distantPast
            // 카메라가 얼어붙지 않게, 세션이 멈춰 있으면 다시 돌린다.
            sessionQueue.async { [weak self] in
                guard let self = self, self.configured, !self.captureSession.isRunning else { return }
                self.captureSession.startRunning()
            }
        }
    }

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
        // v0.3.7 — 연결을 시도하는 동안에는 새 QR 을 읽지 않는다.
        if isPaused || isDetecting { return }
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
        guard !isPaused else { return }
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
