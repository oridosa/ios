import Foundation
import UIKit
import AVFoundation
import Combine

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
    @Published var controlPending = false
    @Published var controlStatusText: String?
    @Published var rightClickMode = false
    /// 마우스 패드(트랙패드) 모드. 기본값은 지금처럼 화면을 직접 누르는 방식(false)이다.
    @Published var touchpadMode = false
    /// 마우스 패드 모드의 가상 커서 위치(0.0~1.0). 매 이동마다 SwiftUI 화면을 다시 그리지 않도록 Published 로 두지 않는다.
    var cursorPoint = CGPoint(x: 0.5, y: 0.5)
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
    /// 실제 수신 fps(1초마다 계산)와 누적 조각 수.
    @Published var receivedFPS = 0
    @Published var totalFragments = 0
    /// v0.3.1 — 버퍼가 말라 시계가 선 횟수와 지금 목표 버퍼(ms). 연결 정보 카드에 작게 보여 준다.
    @Published var underrunCount = 0
    @Published var bufferTargetMS = 0
    @Published var windows: [PCWindow] = []
    @Published var windowsLoaded = false
    /// 새로고침 버튼을 누를 때마다 하나씩 오른다 — 사이드바의 재생목록 카드가 이걸 보고 다시 불러온다.
    @Published var refreshTick = 0

    // 화면 확대(핀치 1~4배)
    @Published var zoomScale: CGFloat = 1.0
    @Published var zoomPan: CGPoint = .zero

    // 외부 TV 출력 / AVPlayer(HLS·파일 바로 재생)
    @Published var externalDisplayConnected = false
    @Published var mediaActive = false

    // 자동 키보드(PC 가 {"typing": true} 보내면 띄운다)
    @Published var autoKeyboardShowTick = 0
    @Published var autoKeyboardHideTick = 0

    let player = StreamPlayer()
    let mediaPlayer = MediaPlayerController()
    let externalDisplay = ExternalDisplayManager()

    private var token: String?
    /// WebSocket `page` 이름표. 앱 실행/연결마다 새로 만들어 아이폰·아이패드가 서로 끊지 않게 한다.
    private var pageId = DuckConnection.makePageId()
    private var wsTask: URLSessionWebSocketTask?
    private var wsSession: URLSession?
    private var pollTimer: Timer?
    private var reconnectAttempt = 0
    private var reconnectScheduled = false
    /// 예약된 재연결을 새 연결·즉시 재접속으로 갈음할 때 오래된 예약이 깨어나지 않게 하는 번호.
    private var reconnectGeneration = 0
    private var intentionalDisconnect = true
    private var frameCount = 0
    private var totalCount = 0
    private var lastCountPublished = Date.distantPast
    private var noticeWork: DispatchWorkItem?
    private var controlTask: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()
    private var lastVodGeneration = -1
    private var hlsSuppressedURL: String?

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
        player.onBufferStats = { [weak self] count, targetMS in
            guard let self = self else { return }
            if self.underrunCount != count { self.underrunCount = count }
            if self.bufferTargetMS != targetMS { self.bufferTargetMS = targetMS }
        }
        mediaPlayer.$isActive
            .receive(on: RunLoop.main)
            .sink { [weak self] active in self?.mediaActive = active }
            .store(in: &bag)
        externalDisplay.start(session: self)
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
        self.controlPending = false
        self.controlStatusText = nil
        self.rightClickMode = false
        self.pageId = DuckConnection.makePageId()
        self.cursorPoint = CGPoint(x: 0.5, y: 0.5)
        self.reconnectAttempt = 0
        self.reconnectScheduled = false
        self.intentionalDisconnect = false
        self.frameCount = 0
        self.totalCount = 0
        self.lastCountPublished = Date()
        self.receivedFPS = 0
        self.totalFragments = 0
        self.underrunCount = 0
        self.bufferTargetMS = 0
        self.lastVodGeneration = -1
        self.hlsSuppressedURL = nil
        self.resetZoom()
        self.mediaPlayer.stop()
        self.autoKeyboardShowTick = 0
        self.autoKeyboardHideTick = 0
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
        controlPending = false
        controlStatusText = nil
        rightClickMode = false
        cursorPoint = CGPoint(x: 0.5, y: 0.5)
        receivedFPS = 0
        totalFragments = 0
        underrunCount = 0
        bufferTargetMS = 0
        mediaPlayer.stop()
        resetZoom()
        hlsSuppressedURL = nil
        lastVodGeneration = -1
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
        reconnectGeneration += 1
        noticeWork?.cancel()
        noticeWork = nil
        notice = nil
        controlTask?.cancel()
        controlTask = nil
        controlPending = false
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
            let state = try await DuckCastAPI.fetchState(connection: connection, token: token,
                                                         query: currentStateQuery())
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.intentionalDisconnect, self.connection == connection else { return }
                self.token = token
                self.applyState(state)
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
            case .denied:
                // full·kicked·wrong_pin 등 PC 가 알려 준 까닭을 그대로 보여 준다.
                fail(message)
                return
            case .http(let code, _) where code == 401 || code == 403 || code == 429:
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
        reconnectGeneration += 1
        let generation = reconnectGeneration
        let attempt = reconnectAttempt
        status = .reconnecting(attempt)
        lastErrorHint = message
        let delay = min(5.0, 0.7 * Double(attempt))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, !self.intentionalDisconnect, self.connection == connection,
                  self.reconnectGeneration == generation else { return }
            self.reconnectScheduled = false
            Task { await self.startConnection(connection) }
        }
    }

    private func fail(_ message: String) {
        reconnectScheduled = false
        reconnectGeneration += 1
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
        guard let url = connection.webSocketURL(page: pageId, token: token) else {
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
                    if data.first == 0x03 {
                        // PC 가 '다시 붙기'(화질 변경·큐 넘침)를 보냈다. 그 연결로는 더 아무것도 보내지 않으므로
                        // 기다리지 말고 바로 새 WebSocket을 연다(실패 횟수에 넣지 않는다).
                        DispatchQueue.main.async { [weak self] in
                            guard let self = self, self.wsTask === task, !self.intentionalDisconnect else { return }
                            self.reopenSocketAfterRestart()
                        }
                        return
                    }
                    self.player.ingest(data)
                    self.noteFrame()
                case .string(let text):
                    self.handleServerText(text)
                @unknown default:
                    break
                }
                self.receiveNext()
            case .failure:
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.wsTask === task else { return }
                    self.handleSocketClosed()
                }
            }
        }
    }

    /// 서버가 보낸 0x03(restart) 처리 — 새 키프레임부터 받도록 새 소켓으로 바로 다시 붙는다.
    private func reopenSocketAfterRestart() {
        guard !intentionalDisconnect, let connection = connection else { return }
        // 그사이 끊김으로 재연결이 예약돼 있으면 새 소켓으로 갈음한다(오래된 예약은 깨우지 않는다).
        reconnectGeneration += 1
        reconnectScheduled = false
        player.ingest(Data([0x03]))
        openSocket(connection: connection, token: token)
    }

    /// PC 가 같은 WebSocket 글자로 보내는 것:
    /// - `{"error":"..."}` 안내
    /// - `{"typing": true|false|null}` (v0.10.0) — 클릭 뒤 PC 커서가 글 쓰는 곳인지.
    private func handleServerText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return
        }
        if let error = object["error"] as? String, !error.isEmpty {
            DispatchQueue.main.async { self.showNotice(error) }
        }
        if let typing = object["typing"] as? Bool {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if typing {
                    if self.controlEnabled { self.autoKeyboardShowTick += 1 }
                } else {
                    self.autoKeyboardHideTick += 1
                }
            }
        }
        // `null`(모를 때)은 지금 상태를 그대로 둔다.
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
        totalCount += 1
        let now = Date()
        let elapsed = now.timeIntervalSince(lastCountPublished)
        if elapsed >= 1.0 {
            lastCountPublished = now
            let fps = Int((Double(frameCount) / max(0.1, elapsed)).rounded())
            let total = totalCount
            frameCount = 0
            DispatchQueue.main.async {
                self.receivedFPS = fps
                self.totalFragments = total
            }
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

    /// `/state` 에 함께 보내는 재생 정보(v0.10.0 자동 화질·HLS).
    private func currentStateQuery() -> DuckCastAPI.StateQuery {
        var query = DuckCastAPI.StateQuery()
        query.gen = lastVodGeneration
        query.vp9 = false
        if mediaPlayer.isActive && mediaPlayer.isHLS {
            query.ct = mediaPlayer.currentTime
            query.ahead = mediaPlayer.playbackAhead
        } else {
            query.ct = 0
            query.ahead = player.aheadSeconds
        }
        return query
    }

    func pollState() {
        guard !intentionalDisconnect, let connection = connection else { return }
        let token = self.token
        let query = currentStateQuery()
        Task { [weak self] in
            guard let state = try? await DuckCastAPI.fetchState(connection: connection, token: token, query: query) else { return }
            DispatchQueue.main.async {
                guard let self = self, self.connection == connection, !self.intentionalDisconnect else { return }
                self.applyState(state)
            }
        }
    }

    /// `/state` → 앱 상태로 옮기고, PC 가 제어 허락을 거둬 간 순간이면 앱 토글도 끈다(v0.3.1 · 클로드 #714).
    private func setPCState(_ state: PCState) {
        let wasAllowed = pcState.controlAllowed
        pcState = state
        if state.controlApp && wasAllowed && !state.controlAllowed {
            autoDisableControlAfterPCRevoked()
        }
    }

    /// PC 가 제어를 끄거나 허락을 거둬(`control.allowed` true→false) 앱의 제어 모드도 자동으로 끈다.
    private func autoDisableControlAfterPCRevoked() {
        let wasOn = controlEnabled || controlPending
        controlTask?.cancel()
        controlTask = nil
        controlPending = false
        controlStatusText = nil
        controlEnabled = false
        if wasOn {
            showNotice("PC에서 제어를 꺼서 제어 모드를 껐어요")
        }
    }

    private func applyState(_ state: PCState) {
        setPCState(state)
        if state.vodGeneration >= 0 {
            lastVodGeneration = state.vodGeneration
        } else if state.mode != "media" {
            lastVodGeneration = -1
        }
        // PC 가 영상 링크를 조각(HLS)으로 내보내면 AVPlayer 로 바로 재생한다.
        if state.mode == "media", !state.vodHLS.isEmpty, let url = URL(string: state.vodHLS) {
            if state.vodHLS != hlsSuppressedURL {
                mediaPlayer.playHLS(url: url, title: state.title)
            }
        } else {
            if state.mode != "media" { hlsSuppressedURL = nil }
            mediaPlayer.stopHLS()
        }
    }

    // MARK: - 바로 재생(파일) · 확대 · 외부 화면

    /// 파일 목록에서 고른 PC 파일을 AVPlayer 로 바로 튼다.
    func playLocalFile(_ source: FilePlaybackSource) {
        guard FileTypeMap.canPlayDirectly(source.fileExtension) else {
            showNotice("이 형식은 아이패드에서 바로 못 틀어요. 재생목록에 넣고 PC에서 틀면 HLS 로 볼 수 있어요.")
            return
        }
        if !pcState.vodHLS.isEmpty {
            hlsSuppressedURL = pcState.vodHLS
        }
        if !mediaPlayer.playFile(source: source) {
            showNotice("이 영상은 바로 열지 못했어요.")
        }
    }

    func updateZoom(scale: CGFloat, pan: CGPoint) {
        let clamped = min(4.0, max(1.0, scale))
        if abs(zoomScale - clamped) > 0.0005 { zoomScale = clamped }
        if abs(zoomPan.x - pan.x) > 0.05 || abs(zoomPan.y - pan.y) > 0.05 {
            zoomPan = pan
        }
    }

    func resetZoom() {
        if zoomScale != 1.0 { zoomScale = 1.0 }
        if zoomPan != .zero { zoomPan = .zero }
    }

    func externalDisplayChanged(_ connected: Bool) {
        let apply = { [weak self] in
            guard let self = self else { return }
            self.externalDisplayConnected = connected
            if connected {
                // 외부 TV 로 보내는 동안 아이패드 화면은 마우스 패드·리모컨으로 쓴다.
                self.touchpadMode = true
                self.showNotice("TV로 보내는 중 — 아이패드를 마우스 패드처럼 써 주세요")
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func refreshExternalDisplay() {
        externalDisplay.refresh()
    }

    // MARK: - 조작 감지(저지연)

    /// 화면 터치·패드 이동·클릭·스크롤·키보드 입력 때 부른다. 1초 동안 초저지연 모드.
    func noteUserInteraction() {
        player.noteInteraction()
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

    /// 제어가 안 될 때 보여 줄 안내(PC v0.10.0 잠금·허락·구버전 구분).
    func controlHint() -> String {
        if pcState.controlLocked {
            return "PC에서 꺼 두었어요. PC에서 켜 주세요"
        }
        if pcState.controlApp {
            if pcState.hasScreenPlaylistAPI {
                // PC v0.10.1 — 앱은 묻지 않고 바로 허락한다(PC 에서 뺀 기기만 PC 에서 묻는다).
                return "제어 모드를 켜면 바로 켜져요. (PC에서 뺀 기기만 PC에서 허락을 물어요.)"
            }
            return "제어 모드를 켜면 PC에서 허락을 묻는 창이 떠요. [허락]을 누르면 켜져요."
        }
        return "PC 덕캐스트 앱에서 'TV에서 이 PC 조종'을 켜 주세요."
    }

    private func requireControl() -> Bool {
        if !controlEnabled {
            showNotice("제어 모드를 켜면 눌러서 조종할 수 있어요.")
            return false
        }
        if !pcState.controlAllowed {
            showNotice(controlHint())
            return false
        }
        return true
    }

    // MARK: - 제어 모드 켜기/끄기 (PC v0.10.0 허락 기기)

    /// Toggle·버튼에서 부른다. 켜는 길은 PC 판에 따라 다르다.
    func requestControl(on: Bool) {
        guard on else {
            turnOffControl()
            return
        }
        if controlPending { return }
        if pcState.controlAllowed {
            // PC 가 이미 켜 둔 상태(PC 체크·이전 허락)라면 바로 켠다.
            controlEnabled = true
            return
        }
        if !pcState.controlApp {
            // 구버전 PC(v0.9.0 등) — 예전처럼 앱 안 토글만 켠다.
            controlEnabled = true
            return
        }
        if pcState.controlLocked {
            showNotice("PC에서 꺼 두었어요. PC에서 켜 주세요")
            return
        }
        startControlAuthFlow()
    }

    private func turnOffControl() {
        controlEnabled = false
        controlTask?.cancel()
        controlTask = nil
        controlPending = false
        controlStatusText = nil
        guard let connection = connection, let token = token else { return }
        if pcState.controlApp || pcState.controlAllowed {
            Task { [weak self] in
                let json = try? await DuckCastAPI.post(connection: connection, path: "/control-mode",
                                                       form: ["on": "0"], token: token)
                DispatchQueue.main.async {
                    self?.applyControlFromResponse(json)
                    self?.pollState()
                }
            }
        }
    }

    private func startControlAuthFlow() {
        guard let connection = connection, let token = token else {
            showNotice("PC 덕캐스트의 PIN을 먼저 확인해 주세요.")
            return
        }
        let key = ControlAuth.shared.keyHex
        let name = ControlAuth.shared.deviceName
        controlPending = true
        controlStatusText = "PC에 허락을 묻는 중…"
        controlTask?.cancel()
        controlTask = Task { [weak self] in
            await self?.runControlAuth(connection: connection, token: token, key: key, name: name)
        }
    }

    /// v0.3.1 (클로드 #714) — 32바이트 열쇠를 매번 http 로 보내지 않는다.
    /// 1) 앱이 `sha256(열쇠)` hex 앞 16자로 기기 번호 `id` 를 직접 계산해 `on=check&id=` 만 묻는다.
    /// 2) 이미 허락된 기기(`allowed`)면 받은 `nonce` 로 바로 `on=1`(증명만 보낸다).
    /// 3) 처음 보는 기기(`new`)일 때만 `on=ask` 로 열쇠·이름을 보내 PC 화면에 허락을 묻는다.
    private func runControlAuth(connection: DuckConnection, token: String, key: String, name: String) async {
        defer {
            DispatchQueue.main.async { [weak self] in
                self?.controlPending = false
                self?.controlStatusText = nil
            }
        }
        do {
            let id = ControlAuth.shared.deviceId(keyHex: key)
            guard !id.isEmpty else {
                await MainActor.run { self.showNotice("기기 열쇠를 읽지 못했어요. 다시 시도해 주세요.") }
                return
            }
            // 1) 번호만으로 먼저 묻는다(열쇠 없이).
            var answer = try await DuckCastAPI.post(connection: connection, path: "/control-mode",
                                                    form: ["on": "check", "id": id], token: token)
            if Task.isCancelled { return }
            await MainActor.run { self.applyControlFromResponse(answer) }
            var state = answer["status"] as? String ?? ""
            // v0.3.2 (클로드 #730) — PC 의 PIN 이 꺼져 있으면 status 없이 error 만 온다.
            // 65초를 기다리지 않고 그 error 를 바로 안내하고 끝낸다.
            if state.isEmpty {
                let message = answer["error"] as? String
                await MainActor.run {
                    self.showNotice((message?.isEmpty == false ? message : nil) ?? "제어를 켜지 못했어요.")
                }
                return
            }
            if state == "new" {
                // 2) 처음 보는 기기만 — 이때 한 번 열쇠를 보내 PC 화면에 허락을 묻는다.
                answer = try await DuckCastAPI.post(connection: connection, path: "/control-mode",
                                                    form: ["on": "ask", "key": key, "name": name], token: token)
                if Task.isCancelled { return }
                await MainActor.run { self.applyControlFromResponse(answer) }
                state = answer["status"] as? String ?? ""
                if state == "new" || state.isEmpty {
                    let message = answer["error"] as? String
                    await MainActor.run {
                        self.showNotice((message?.isEmpty == false ? message : nil) ?? "PC에서 허락을 받지 못했어요.")
                    }
                    return
                }
            }
            if state == "refused" {
                await MainActor.run { self.showNotice("PC에서 허락하지 않았어요.") }
                return
            }
            if state == "allowed" {
                let nonce = answer["nonce"] as? String ?? ""
                if !nonce.isEmpty {
                    await finishControlAuth(connection: connection, token: token, key: key, id: id, nonce: nonce)
                    return
                }
            }
            if state == "waiting" {
                await MainActor.run {
                    self.controlStatusText = "PC 화면의 [허락]을 눌러 주세요"
                    self.showNotice("PC 화면에 뜬 [허락]을 눌러 주세요")
                }
            }
            // 3) 허락될 때까지 0.8초마다 번호(id)만으로 다시 묻는다(PC 의 묻는 창은 1분, 문제는 1분).
            //    v0.10.1 앱은 `ask` 가 바로 `allowed`(nonce 없음)로 오므로 기다리지 않고 곧장 `check` 로 문제를 받는다.
            let deadline = Date().addingTimeInterval(65)
            var waitNanos: UInt64 = state == "allowed" ? 0 : 800_000_000
            while Date() < deadline {
                if Task.isCancelled { return }
                if waitNanos > 0 {
                    try? await Task.sleep(nanoseconds: waitNanos)
                    if Task.isCancelled { return }
                }
                waitNanos = 800_000_000
                let check = try await DuckCastAPI.post(connection: connection, path: "/control-mode",
                                                       form: ["on": "check", "id": id], token: token)
                if Task.isCancelled { return }
                await MainActor.run { self.applyControlFromResponse(check) }
                let next = check["status"] as? String ?? ""
                if next.isEmpty {
                    // v0.3.2 — 그사이 PC 의 PIN 이 꺼지면 status 없이 error 만 온다. 바로 안내하고 끝낸다.
                    let message = check["error"] as? String
                    await MainActor.run {
                        self.showNotice((message?.isEmpty == false ? message : nil) ?? "제어를 켜지 못했어요.")
                    }
                    return
                }
                if next == "allowed" {
                    let nonce = check["nonce"] as? String ?? ""
                    if nonce.isEmpty { continue }
                    await finishControlAuth(connection: connection, token: token, key: key, id: id, nonce: nonce)
                    return
                }
                if next == "refused" {
                    await MainActor.run { self.showNotice("PC에서 허락하지 않았어요.") }
                    return
                }
                if next == "new" {
                    await MainActor.run { self.showNotice("허락이 풀렸어요. 다시 시도해 주세요.") }
                    return
                }
            }
            await MainActor.run { self.showNotice("PC의 응답이 없어요. 다시 시도해 주세요.") }
        } catch {
            if Task.isCancelled { return }
            await MainActor.run { self.showNotice(DuckCastSession.describe(error)) }
        }
    }

    /// 받은 한 번짜리 문제(nonce)에 열쇠로 답해(`HMAC-SHA256`) 제어를 켠다.
    private func finishControlAuth(connection: DuckConnection, token: String, key: String,
                                   id: String, nonce: String) async {
        do {
            let proof = ControlAuth.shared.proof(nonce: nonce, keyHex: key)
            let on = try await DuckCastAPI.post(connection: connection, path: "/control-mode",
                                                form: ["on": "1", "id": id, "nonce": nonce, "proof": proof],
                                                token: token)
            if Task.isCancelled { return }
            await MainActor.run {
                self.applyControlFromResponse(on)
                self.controlStatusText = nil
                if on["ok"] as? Bool ?? false {
                    self.controlEnabled = true
                    self.showNotice("제어를 켰어요")
                } else {
                    let message = on["error"] as? String
                    self.showNotice((message?.isEmpty == false ? message : nil) ?? "제어를 켜지 못했어요.")
                }
            }
        } catch {
            if Task.isCancelled { return }
            await MainActor.run { self.showNotice(DuckCastSession.describe(error)) }
        }
    }

    /// `/control-mode` 답에 함께 온 `control` 을 지금 상태에 반영한다.
    func applyControlFromResponse(_ json: [String: Any]?) {
        guard let control = json?["control"] as? [String: Any] else { return }
        var state = pcState
        PCState.applyControl(control, to: &state)
        setPCState(state)
    }

    func pointerMove(x: Double, y: Double) {
        noteUserInteraction()
        // PC 가 조종을 허락하지 않았으면 이동도 보내지 않는다(거절 안내가 줄줄이 뜨지 않게).
        guard controlEnabled, status.isConnected, pcState.controlAllowed else { return }
        send(["t": "m", "x": x, "y": y])
    }

    func click(x: Double, y: Double, right: Bool) {
        noteUserInteraction()
        guard requireControl() else { return }
        if right {
            send(["t": "c", "x": x, "y": y, "b": "right"])
        } else {
            // v0.10.0 — 글 쓰는 곳을 눌렀는지 PC 가 같은 소켓으로 {"typing": true} 로 알려 준다.
            send(["t": "c", "x": x, "y": y, "b": "left", "kb": 1])
        }
    }

    func dragDown(x: Double, y: Double) {
        noteUserInteraction()
        guard requireControl() else { return }
        send(["t": "d", "x": x, "y": y, "b": "left"])
    }

    func dragUp(x: Double, y: Double) {
        noteUserInteraction()
        guard controlEnabled, status.isConnected, pcState.controlAllowed else { return }
        send(["t": "u", "x": x, "y": y, "b": "left", "kb": 1])
    }

    func wheel(dx: Double, dy: Double) {
        noteUserInteraction()
        guard controlEnabled, status.isConnected, pcState.controlAllowed else { return }
        if abs(dy) >= abs(dx) {
            send(["t": "w", "dy": dy])
        } else {
            send(["t": "w", "dx": dx])
        }
    }

    func sendKey(_ name: String) {
        noteUserInteraction()
        guard requireControl() else { return }
        send(["t": "k", "k": name])
    }

    func sendText(_ text: String) {
        noteUserInteraction()
        guard !text.isEmpty, controlEnabled, status.isConnected else { return }
        if !pcState.controlAllowed {
            showNotice(controlHint())
            return
        }
        let chunk = String(text.prefix(200))
        send(["t": "s", "s": chunk])
    }

    // MARK: - 보낼 것 고르기(v0.9.0 /windows)

    /// `quiet` 면 실패 안내를 띄우지 않는다(새로고침처럼 곁들여 부를 때).
    func refreshWindows(quiet: Bool = false) {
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
                        if !quiet {
                            let message = json["error"] as? String ?? "창 목록을 받지 못했어요."
                            self.showNotice(message)
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.windowsLoaded = true
                    self?.windows = []
                    if !quiet { self?.showNotice(DuckCastSession.describe(error)) }
                }
            }
        }
    }

    // MARK: - 새로고침 · 재생목록 넘기기(v0.3.1)

    /// 사이드바 상단 [새로고침] — 연결돼 있으면 **다시 로그인하지 않고** 스트림(WebSocket)만 새로 붙이고
    /// `/state`·창 목록을 바로 다시 불러온다(제어 권한·토글은 그대로 둔다).
    /// 끊기거나 실패한 상태일 때만 처음부터 다시 연결(`retry`)한다.
    /// 재생목록 카드는 `refreshTick` 이 오르면 스스로 다시 불러온다.
    func refreshAll() {
        guard connection != nil else { return }
        if status.isConnected {
            reopenSocketAfterRestart()
            pollState()
            refreshWindows(quiet: true)
        } else if case .idle = status {
            return
        } else {
            retry()
        }
        refreshTick += 1
        showNotice("새로고침했어요")
    }

    /// PC 재생목록의 다음/이전(v0.6.7+ `POST /playlist` 8765) — 화면 PIN 세션만으로 된다(파일 PIN 불필요).
    /// PC 가 TV 로 보고 있을 때는 PC 가 거절한다(그건 파일 8766 쪽 `do=next/prev` 가 맡는다).
    func stepPlaylist(_ direction: String) {
        guard direction == "next" || direction == "prev" else { return }
        guard let connection = connection else { return }
        let token = self.token
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/playlist",
                                                      form: ["d": direction], token: token)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    if json["ok"] as? Bool ?? false {
                        self.pollState()
                        self.pollStateBurst()
                    } else {
                        let message = json["error"] as? String ?? "넘기지 못했어요."
                        self.showNotice(message)
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    // MARK: - 재생목록 · 링크 바로 재생 (PC v0.10.1 · 8765 화면 PIN 쿠키만, v0.3.2)

    /// `GET /api/playlists?name=` (8765) — 8766 파일 서버 없이 화면 PIN 세션만으로 재생목록을 본다.
    func screenPlaylists(name: String) async throws -> PlaylistShow {
        let current: (connection: DuckConnection, token: String?)? = await MainActor.run { [weak self] in
            guard let self = self, let connection = self.connection else { return nil }
            return (connection, self.token)
        }
        guard let current = current else {
            throw ScreenPlaylistError.notConnected
        }
        return try await DuckCastAPI.screenPlaylists(connection: current.connection, token: current.token, name: name)
    }

    /// `POST /api/playlist` (8765, 본문 JSON 8KB 이내) — `do=create|add|remove|move|play|next|prev`.
    func screenPlaylistAct(_ body: [String: Any]) async throws -> PlaylistShow {
        let current: (connection: DuckConnection, token: String?)? = await MainActor.run { [weak self] in
            guard let self = self, let connection = self.connection else { return nil }
            return (connection, self.token)
        }
        guard let current = current else {
            throw ScreenPlaylistError.notConnected
        }
        return try await DuckCastAPI.screenPlaylistAct(connection: current.connection, token: current.token, body: body)
    }

    /// PC 모드가 막 바뀐 직후(링크 재생 시작 등) `/state` 를 몇 번 더 물어 HLS 주소를 빨리 받는다.
    func pollStateBurst() {
        for delay in [0.4, 0.9, 1.6, 2.6, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.pollState()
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
