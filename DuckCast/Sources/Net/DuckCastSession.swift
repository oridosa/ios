import Foundation
import UIKit
import AVFoundation

enum SessionStatus: Equatable {
    case idle
    case connecting
    case connected
    case reconnecting(Int)
    case failed(String)

    var text: String {
        switch self {
        case .idle:
            return "연결 안 됨"
        case .connecting:
            return "PC에 연결하는 중…"
        case .connected:
            return "연결됨"
        case .reconnecting(let attempt):
            return "다시 연결하는 중… (\(attempt))"
        case .failed(let message):
            return message
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// DuckCast 연결 하나를 다루는 상태 그릇.
/// - PIN 로그인(쿠키 토큰) → `/state` 확인 → `/ws?fmt=h264` WebSocket 수신
/// - 같은 WebSocket 위로 제어 명령(JSON 글자)을 보낸다
/// - 2초마다 `/state` 를 물어 조종 허용·보낼 창·회전 값을 새로 받는다
final class DuckCastSession: NSObject, ObservableObject {

    @Published var connection: DuckConnection?
    @Published var status: SessionStatus = .idle
    @Published var pcState = PCState()
    @Published var notice: String?
    @Published var lastErrorHint: String?
    @Published var requestScan = false

    @Published var controlEnabled = false
    @Published var rightClickMode = false
    @Published var fitFill = false {
        didSet { player.setVideoGravity(fill: fitFill) }
    }
    @Published var muted = false {
        didSet { player.setMuted(muted) }
    }
    @Published var volume: Double = 1.0 {
        didSet { player.setVolume(Float(volume)) }
    }

    @Published var hasAudio = false
    @Published var videoSize: CGSize = .zero
    @Published var receivedCount = 0
    @Published var windows: [PCWindow] = []
    @Published var windowsLoaded = false

    let player = StreamPlayer()

    private var token: String?
    private var wsTask: URLSessionWebSocketTask?
    private var wsSession: URLSession?
    private var pollTimer: Timer?
    private var reconnectAttempt = 0
    private var reconnectScheduled = false
    private var intentionalDisconnect = true
    private var frameCount = 0
    private var lastCountPublished = Date.distantPast
    private var noticeWork: DispatchWorkItem?

    override init() {
        super.init()
        player.onVideoSize = { [weak self] size in
            DispatchQueue.main.async { self?.videoSize = size }
        }
        player.onAudioChange = { [weak self] has in
            DispatchQueue.main.async { self?.hasAudio = has }
        }
        player.onEvent = { [weak self] message in
            DispatchQueue.main.async { self?.showNotice(message) }
        }
    }

    // MARK: - 연결 / 끊기

    func connect(_ connection: DuckConnection) {
        disconnectInternal(resetPlayer: true)
        self.connection = connection
        self.status = .connecting
        self.pcState = PCState()
        self.videoSize = .zero
        self.hasAudio = false
        self.windows = []
        self.windowsLoaded = false
        self.notice = nil
        self.lastErrorHint = nil
        self.controlEnabled = false
        self.rightClickMode = false
        self.reconnectAttempt = 0
        self.reconnectScheduled = false
        self.intentionalDisconnect = false
        configureAudioSession()
        UIApplication.shared.isIdleTimerDisabled = true
        startPolling()
        Task { [weak self] in
            await self?.startConnection(connection)
        }
    }

    func disconnect(requestScan: Bool = false) {
        let shouldScan = requestScan
        disconnectInternal(resetPlayer: true)
        connection = nil
        status = .idle
        pcState = PCState()
        videoSize = .zero
        hasAudio = false
        windows = []
        windowsLoaded = false
        controlEnabled = false
        rightClickMode = false
        self.requestScan = shouldScan
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func retry() {
        guard let connection = connection else { return }
        connect(connection)
    }

    private func disconnectInternal(resetPlayer: Bool) {
        intentionalDisconnect = true
        stopPolling()
        reconnectScheduled = false
        reconnectAttempt = 0
        noticeWork?.cancel()
        noticeWork = nil
        notice = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
        token = nil
        if resetPlayer {
            player.reset()
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try session.setActive(true)
        } catch {
            // 소리 설정 실패는 조용히 넘어간다(영상은 계속).
        }
    }

    // MARK: - 로그인 + 상태 + WebSocket 열기

    private func startConnection(_ connection: DuckConnection) async {
        do {
            let token = try await DuckCastAPI.login(connection: connection)
            let state = try await DuckCastAPI.fetchState(connection: connection, token: token)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.intentionalDisconnect, self.connection == connection else { return }
                self.token = token
                self.pcState = state
                self.openSocket(connection: connection, token: token)
            }
        } catch {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.intentionalDisconnect, self.connection == connection else { return }
                self.handleConnectFailure(error)
            }
        }
    }

    private func handleConnectFailure(_ error: Error) {
        let message = DuckCastSession.describe(error)
        if let apiError = error as? DuckCastAPIError {
            switch apiError {
            case .pinIncorrect, .badURL:
                fail(message)
                return
            case .http(let code, _) where code == 401 || code == 403:
                fail(message)
                return
            default:
                break
            }
        }
        if reconnectAttempt >= 4 {
            fail(message)
        } else {
            scheduleReconnect(message: message)
        }
    }

    private func scheduleReconnect(message: String) {
        guard !intentionalDisconnect, !reconnectScheduled, let connection = connection else { return }
        if reconnectAttempt >= 4 {
            fail(message)
            return
        }
        reconnectScheduled = true
        reconnectAttempt += 1
        let attempt = reconnectAttempt
        status = .reconnecting(attempt)
        lastErrorHint = message
        let delay = min(5.0, 0.7 * Double(attempt))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, !self.intentionalDisconnect, self.connection == connection else { return }
            self.reconnectScheduled = false
            Task { await self.startConnection(connection) }
        }
    }

    private func fail(_ message: String) {
        reconnectScheduled = false
        status = .failed(message)
        stopPolling()
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func openSocket(connection: DuckConnection, token: String?) {
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsSession?.invalidateAndCancel()
        guard let url = connection.webSocketURL() else {
            fail("주소를 만들지 못했어요.")
            return
        }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 0
        config.waitsForConnectivity = false
        config.httpShouldSetCookies = false
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "duckcast.websocket"
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        wsSession = session

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(DuckCastAPI.userAgent, forHTTPHeaderField: "User-Agent")
        if let token = token {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 32 * 1024 * 1024
        wsTask = task
        task.resume()
        receiveNext()
    }

    private func receiveNext() {
        guard let task = wsTask else { return }
        task.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .data(let data):
                    self.player.ingest(data)
                    self.noteFrame()
                case .string(let text):
                    self.handleServerText(text)
                @unknown default:
                    break
                }
                self.receiveNext()
            case .failure:
                DispatchQueue.main.async { self.handleSocketClosed() }
            }
        }
    }

    private func handleServerText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return
        }
        if let error = object["error"] as? String, !error.isEmpty {
            DispatchQueue.main.async { self.showNotice(error) }
        }
    }

    private func handleSocketClosed() {
        guard !intentionalDisconnect, connection != nil, !reconnectScheduled else { return }
        switch status {
        case .connecting, .connected, .reconnecting:
            scheduleReconnect(message: "PC와의 연결이 끊겼어요.")
        case .idle, .failed:
            break
        }
    }

    private func noteFrame() {
        frameCount += 1
        let now = Date()
        if now.timeIntervalSince(lastCountPublished) >= 1.0 {
            lastCountPublished = now
            let value = frameCount
            DispatchQueue.main.async { self.receivedCount = value }
        }
    }

    // MARK: - /state 주기 확인

    private func startPolling() {
        stopPolling()
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.pollState()
        }
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func pollState() {
        guard !intentionalDisconnect, let connection = connection else { return }
        let token = self.token
        Task { [weak self] in
            guard let state = try? await DuckCastAPI.fetchState(connection: connection, token: token) else { return }
            DispatchQueue.main.async {
                guard let self = self, self.connection == connection, !self.intentionalDisconnect else { return }
                self.pcState = state
            }
        }
    }

    // MARK: - 제어 명령

    private func send(_ command: [String: Any]) {
        guard status.isConnected, let task = wsTask else {
            showNotice("아직 PC와 연결되지 않았어요.")
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: command),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { [weak self] error in
            guard let error = error else { return }
            DispatchQueue.main.async {
                self?.showNotice("조종 명령을 보내지 못했어요: \(error.localizedDescription)")
            }
        }
    }

    private func requireControl() -> Bool {
        if !controlEnabled {
            showNotice("제어 모드를 켜면 눌러서 조종할 수 있어요.")
            return false
        }
        if !pcState.controlAllowed {
            showNotice("PC 덕캐스트 앱에서 'TV에서 이 PC 조종'을 켜 주세요.")
            return false
        }
        return true
    }

    func pointerMove(x: Double, y: Double) {
        guard controlEnabled, status.isConnected else { return }
        send(["t": "m", "x": x, "y": y])
    }

    func click(x: Double, y: Double, right: Bool) {
        guard requireControl() else { return }
        send(["t": "c", "x": x, "y": y, "b": right ? "right" : "left"])
    }

    func dragDown(x: Double, y: Double) {
        guard controlEnabled, status.isConnected else { return }
        send(["t": "d", "x": x, "y": y, "b": "left"])
    }

    func dragUp(x: Double, y: Double) {
        guard controlEnabled, status.isConnected else { return }
        send(["t": "u", "x": x, "y": y, "b": "left"])
    }

    func wheel(dx: Double, dy: Double) {
        guard controlEnabled, status.isConnected else { return }
        if abs(dy) >= abs(dx) {
            send(["t": "w", "dy": dy])
        } else {
            send(["t": "w", "dx": dx])
        }
    }

    func sendKey(_ name: String) {
        guard requireControl() else { return }
        send(["t": "k", "k": name])
    }

    func sendText(_ text: String) {
        guard !text.isEmpty, controlEnabled, status.isConnected else { return }
        if !pcState.controlAllowed {
            showNotice("PC 덕캐스트 앱에서 'TV에서 이 PC 조종'을 켜 주세요.")
            return
        }
        let chunk = String(text.prefix(200))
        send(["t": "s", "s": chunk])
    }

    // MARK: - 보낼 것 고르기(v0.9.0 /windows)

    func refreshWindows() {
        guard let connection = connection else { return }
        let token = self.token
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/windows",
                                                      form: ["d": "list"], token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    let ok = json["ok"] as? Bool ?? false
                    self.windowsLoaded = true
                    if ok {
                        self.windows = PCWindow.list(from: json)
                    } else {
                        self.windows = []
                        let message = json["error"] as? String ?? "창 목록을 받지 못했어요."
                        self.showNotice(message)
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.windowsLoaded = true
                    self?.windows = []
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    func chooseWindow(_ how: String, id: String = "") {
        guard let connection = connection else { return }
        let token = self.token
        Task { [weak self] in
            do {
                var form = ["d": how]
                if !id.isEmpty {
                    form["w"] = id
                }
                let json = try await DuckCastAPI.post(connection: connection, path: "/windows",
                                                      form: form, token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if json["ok"] as? Bool ?? false {
                        if let text = json["text"] as? String, !text.isEmpty {
                            self.showNotice(text)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            self.refreshWindows()
                        }
                    } else {
                        self.showNotice(json["error"] as? String ?? "바꾸지 못했어요.")
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    // MARK: - 회전

    func rotateScreen(_ degrees: Int) {
        guard let connection = connection else { return }
        let token = self.token
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/rotate",
                                                      form: ["deg": String(degrees)], token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if json["ok"] as? Bool ?? false {
                        self.showNotice(degrees == 0 ? "화면을 돌리지 않아요" : "PC 화면을 \(degrees)° 돌렸어요")
                        self.pollState()
                    } else {
                        self.showNotice(json["error"] as? String ?? "회전을 바꾸지 못했어요.")
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    // MARK: - 안내 문구

    func showNotice(_ message: String) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.showNotice(text) }
            return
        }
        noticeWork?.cancel()
        notice = text
        let work = DispatchWorkItem { [weak self] in
            if self?.notice == text {
                self?.notice = nil
            }
        }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    static func describe(_ error: Error) -> String {
        if let api = error as? DuckCastAPIError, let text = api.errorDescription {
            return text
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cannotConnectToHost:
                return "PC에 연결하지 못했어요. 같은 와이파이인지, PC에서 '송출 시작'을 눌렀는지 확인해 주세요."
            case .timedOut:
                return "PC의 응답이 없어요. 주소와 방화벽을 확인해 주세요."
            case .notConnectedToInternet, .networkConnectionLost:
                return "와이파이가 끊겼어요. 같은 와이파이에 연결돼 있는지 확인해 주세요."
            default:
                return "연결 오류: \(urlError.localizedDescription)"
            }
        }
        return error.localizedDescription
    }
}

// MARK: - URLSessionWebSocketDelegate

extension DuckCastSession: URLSessionWebSocketDelegate {
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.wsTask === webSocketTask else { return }
            self.reconnectAttempt = 0
            self.reconnectScheduled = false
            self.lastErrorHint = nil
            self.status = .connected
            self.pollState()
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.wsTask === webSocketTask else { return }
            self.handleSocketClosed()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let ws = self.wsTask, ws === task else { return }
            self.handleSocketClosed()
        }
    }
}
