import SwiftUI
import AVFoundation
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

final class QRCameraViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Bool)?

    private let captureSession = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "duckcast.qr.session")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var configured = false
    private var lastValue = ""
    private var lastReportDate = Date.distantPast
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

    /// 메인 스레드에서 미리보기 방향을 다시 잡는다. 회전·세션 설정이 끝난 뒤 이걸 불러야
    /// 그때 생긴 `previewLayer.connection` 에 방향이 반영된다.
    private func scheduleOrientationUpdate() {
        DispatchQueue.main.async { [weak self] in
            self?.updateVideoOrientation()
        }
    }

    private func updateVideoOrientation() {
        guard let connection = previewLayer?.connection,
              connection.isVideoOrientationSupported else { return }
        let orientation = view.window?.windowScene?.interfaceOrientation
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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        checkPermissionAndConfigure()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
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
            if self.captureSession.inputs.isEmpty {
                let backCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(for: .video)
                if let device = backCamera {
                    if device.isFocusModeSupported(.continuousAutoFocus) {
                        try? device.lockForConfiguration()
                        device.focusMode = .continuousAutoFocus
                        // 초점 거리 제한은 두지 않는다(기본 .none) — 모니터 거리의 QR도 선명하게 잡히도록.
                        device.unlockForConfiguration()
                    }
                    if let input = try? AVCaptureDeviceInput(device: device),
                       self.captureSession.canAddInput(input) {
                        self.captureSession.addInput(input)
                    }
                }
            }
            let output = AVCaptureMetadataOutput()
            if self.captureSession.canAddOutput(output) {
                self.captureSession.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                if output.availableMetadataObjectTypes.contains(.qr) {
                    output.metadataObjectTypes = [.qr]
                }
            }
            self.captureSession.commitConfiguration()
            // 세션 구성이 끝나야 미리보기 연결(previewLayer.connection)이 생긴다.
            // 그 전에 잡은 방향은 소용없으므로 구성 뒤·시작 뒤 메인에서 반드시 다시 맞춘다.
            self.scheduleOrientationUpdate()
            if !self.captureSession.isRunning {
                self.captureSession.startRunning()
            }
            self.scheduleOrientationUpdate()
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        for connection: AVCaptureConnection) {
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              object.type == .qr,
              let value = object.stringValue,
              !value.isEmpty else {
            return
        }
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
