import Foundation
import UIKit
import AVFoundation
import Combine
import GameController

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

/// v0.3.12 — 링크 재생 모드 반복 설정(`끔` → `전체 반복` → `한 곡 반복` → `끔`).
enum MediaRepeatMode: String {
    case off
    case all
    case one

    var next: MediaRepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var title: String {
        switch self {
        case .off: return "반복 끔"
        case .all: return "전체 반복"
        case .one: return "한 곡 반복"
        }
    }

    var symbolName: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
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
    /// v0.3.3 — 화면 비율 모드(원본 비율 / 가득 채우기 / 늘리기).
    @Published var fitMode: VideoFitMode = .aspectFit {
        didSet { player.setVideoGravity(mode: fitMode) }
    }
    /// v0.3.3 — 잠금모드. 켜면 화면 터치·PC 조종·사이드바 조작을 모두 막고,
    /// 화면 구석의 자물쇠를 옆으로 밀어야 풀린다.
    @Published var uiLocked = false
    /// 마우스 패드 모드의 가상 커서 위치(0.0~1.0). 매 이동마다 SwiftUI 화면을 다시 그리지 않도록 Published 로 두지 않는다.
    var cursorPoint = CGPoint(x: 0.5, y: 0.5)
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
    /// v0.3.4 · PC v0.10.3 — 한 번에 고를 수 있는 창 수(`/windows.max`, 기본 2)와 고른 차례·소리 창.
    @Published var windowMax = 2
    @Published var selectedWindowIDs: [String] = []
    @Published var soundWindowID: String?
    /// 새로고침 버튼을 누를 때마다 하나씩 오른다 — 사이드바의 재생목록 카드가 이걸 보고 다시 불러온다.
    @Published var refreshTick = 0

    /// v0.3.4 — 영상 모드(부드러운/즉각)·블루투스 키보드·PC 입력칸 글
    /// 기본값은 부드러운 영상 모드(인덕 님 결정). UserDefaults 에 기억한다.
    @Published var streamMode: StreamMode = .smooth
    /// v0.3.13 — `가상키보드 끄기/켜기` 버튼은 UI 에서 완전히 없앴다. 블루투스 키보드가 붙어 있으면
    /// (`GCKeyboard.coalesced` 감지) 자동으로 가상키보드를 끄고, 분리되면 기본 동작으로 돌아간다.
    /// `GCKeyboard.coalesced != nil` — 블루투스 키보드가 붙어 있는지.
    @Published var hardwareKeyboardConnected: Bool = false
    /// PC 가 같은 소켓으로 보낸 `{"typing":true,"field":{"text":"…"}}` 를 입력바에 비추기 위한 값.
    @Published var typingPromptTick = 0
    @Published var typingPrefill: String? = nil

    // v0.3.3 · PC v0.10.2 — PC 에서 복사한 링크(`GET /api/clipboard`)
    @Published var clipItems: [PCClipItem] = []
    /// v0.3.12 · PC v0.10.10 (클로드 #867 규격 다) — 최근 5개 글(비밀 글은 미리보기 없이 길이만).
    @Published var clipTexts: [PCClipTextItem] = []
    /// `GET /api/clipboard/text?id=..` 로 받아 둔 전체 글(복사·보기용).
    @Published var clipTextData: [String: String] = [:]
    /// v0.3.12 — PC 가 보관한 최신 이미지 2장과 그 썸네일(`w=320`) 데이터.
    @Published var clipImages: [PCClipImage] = []
    @Published var clipImageThumbs: [String: Data] = [:]
    @Published var clipOn = false
    @Published var clipLoaded = false
    @Published var clipLoading = false
    @Published var clipError: String?
    /// 사이드바 `[유튜브·영상 링크]` 칸에 채워 넣을 글(클립보드 항목·현재 재생 링크가 채운다).
    @Published var linkDraft: String = "" {
        didSet {
            // v0.3.13 빌드 26 · 클로드 #890 — 가려 둔 비밀 주소(`host/…`)를 사용자가 고치거나 지우면
            // 기억해 둔 원본 주소도 버린다.
            if !secretCurrentDisplay.isEmpty && linkDraft != secretCurrentDisplay {
                secretCurrentURL = nil
                secretCurrentDisplay = ""
            }
        }
    }
    /// v0.3.13 빌드 26 · 클로드 #890 — `GET /api/current_url` 이 `secret == true` 로 가려 준 주소의 **원본**.
    /// 입력 칸에는 `host/…` 만 보여 주고, `[▶ 바로 재생]` 은 이 원본 주소를 보낸다(메모리에만 둔다).
    @Published var secretCurrentURL: String? = nil
    /// 가려서 입력 칸에 채운 표시 문자열(`host/…`). 칸이 이 값 그대로일 때만 원본을 쓴다.
    @Published var secretCurrentDisplay: String = ""
    /// 지금 PC 가 재생 중인 영상의 주소(앱이 시작했거나 클립보드에서 찾음 — `/state` 에는 주소가 없다).
    @Published var currentPlayURL: String = ""
    /// v0.3.14 — `최근 재생`(최대 5개 · 최신순 · `UserDefaults` 저장). 앱에서 링크를 바로 재생할 때마다 자동 기록한다.
    @Published var recentPlayed: [RecentPlayedItem] = []
    /// v0.3.14 — `최근 재생` 최대 개수(6번째부터 가장 오래된 항목 자동 삭제).
    static let recentPlayedLimit = 5
    static let recentPlayedKey = "duckcast.recentPlayed.v1"
    /// v0.3.14 — PC 단축키(Win+Shift+Q 등)로 조종이 해제됐음을 기억한다(`제어 모드`를 다시 누를 때 친절한 안내).
    private var controlRevokedByPCKey = false
    private var controlRevokedKey = "Win+Shift+Q"
    /// v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — `/state.control.off_no` 의 마지막 값.
    /// 처음 받은 값은 외워 두기만 하고, 그 뒤 커졌을 때만 해제 이벤트로 보고 토스트한다.
    private var lastControlOffNo: Int? = nil

    /// PC 단축키로 조종이 해제된 뒤(아직 다시 허용되지 않음) 보여 줄 안내. 아니면 nil.
    /// v0.3.14 빌드 28 · 클로드 `#898` — 단축키 해제 때도 PC 가 보낸 `off_text` 가 있으면 그 글을 그대로 보여 준다
    /// (가림막만 걷은 첫 번째 누름은 잠기지 않아 앱에서 바로 다시 켤 수 있다 — PC 글에 그 안내가 들어 있다).
    var controlRevokedHint: String? {
        guard controlRevokedByPCKey, !pcState.controlAllowed else { return nil }
        let text = pcState.controlOffText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        return "PC 단축키(\(controlRevokedKey)) 등으로 조종이 해제됐어요. PC에서 다시 허용해 주세요."
    }

    /// v0.3.14 — `최근 재생`에 링크를 기록한다(중복은 맨 위로 이동, 6번째부터 오래된 항목 삭제).
    func recordRecentPlayed(url: String, title: String = "") {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let previous = recentPlayed.first(where: { $0.url == trimmed })
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let keptTitle = cleanTitle.isEmpty ? (previous?.title ?? "") : cleanTitle
        var list = recentPlayed.filter { $0.url != trimmed }
        list.insert(RecentPlayedItem(url: trimmed, title: keptTitle, playedAt: Date().timeIntervalSince1970), at: 0)
        if list.count > DuckCastSession.recentPlayedLimit {
            list = Array(list.prefix(DuckCastSession.recentPlayedLimit))
        }
        recentPlayed = list
        saveRecentPlayed()
    }

    /// v0.3.14 — 재생 중 PC 가 알려 준 제목으로 `최근 재생` 항목 제목을 채운다.
    func updateRecentPlayedTitle(url: String, title: String) {
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, !cleanTitle.isEmpty,
              let index = recentPlayed.firstIndex(where: { $0.url == trimmedURL }),
              recentPlayed[index].title != cleanTitle else { return }
        recentPlayed[index].title = cleanTitle
        saveRecentPlayed()
    }

    private func loadRecentPlayed() {
        guard let data = UserDefaults.standard.data(forKey: DuckCastSession.recentPlayedKey),
              let rows = try? JSONDecoder().decode([RecentPlayedItem].self, from: data) else { return }
        recentPlayed = Array(rows.prefix(DuckCastSession.recentPlayedLimit))
    }

    private func saveRecentPlayed() {
        guard let data = try? JSONEncoder().encode(recentPlayed) else { return }
        UserDefaults.standard.set(data, forKey: DuckCastSession.recentPlayedKey)
    }

    /// v0.3.6 · PC v0.10.4 (#807-7, #809) — 앱 안 '외부 연결(임시 주소)' 제어
    /// v0.3.13 · PC v0.10.12 — `GET /current_url` 을 부르는 동안 표시.
    @Published var currentURLBusy = false
    /// v0.3.13 · PC v0.10.12 — `POST /privacy` 를 보내는 동안 표시.
    @Published var privacyBusy = false
    /// v0.3.13 빌드 25 · PC v0.10.12 — `POST /api/shutdown` 응답을 기다리는 중(두 번 눌러 두 번 보내지 않게).
    @Published var shutdownBusy = false
    /// v0.3.13 빌드 26 · PC v0.10.12 (`#890`) — PC 끄기 카운트다운 남은 초(`/state.shutdown.left`).
    /// 받은 시각과 함께 기억해 화면에서 1초마다 줄여 보여 준다(0 이면 세는 중이 아님).
    @Published private(set) var shutdownLeft = 0
    /// v0.3.13 — 도구창(오른쪽 오버레이)의 특정 카드를 열어 달라는 요청(상·하단 단축바의 카드 바로가기·창 선택).
    @Published var toolCardRequestTick = 0
    private(set) var toolCardRequest: ToolCardID? = nil

    /// 카드 바로가기 — 도구창을 열고 그 카드를 펼친다(ControlPanelView 가 듣는다).
    func requestToolCard(_ id: ToolCardID) {
        toolCardRequest = id
        toolCardRequestTick &+= 1
    }
    /// `/state.door.phase` — `off` | `opening` | `open`.
    @Published var outsideControlPhase: String = "off"
    @Published var outsideControlLeft: Int = 0
    @Published var outsideControlMost: Int = 0
    /// 주소·코드는 `POST /outside` 답에만 온다(집 안에서 열기·새 코드가 될 때 받는다).
    @Published var outsideControlAddress: String = ""
    @Published var outsideControlCode: String = ""
    /// v0.3.9 · PC v0.10.7 (클로드 #842) — `/outside` 응답의 `link`(`https://주소/#dc=1&c=코드`, 쓴 코드면 `""`). 있으면 그대로 QR 로 그린다.
    @Published var outsideControlLink: String = ""
    /// `/state.door.can` — 이 기기에서 열기·새 코드를 할 수 있는 상태인지(false 면 [켜기]를 흐리게).
    @Published var outsideControlCan: Bool = false
    /// v0.3.7 · PC v0.10.5 (규격 가) — `/state.door.why`: `can == false` 인 까닭(예: "PC 에서 연결 프로그램을 받는 중이에요(37%)").
    @Published var outsideControlWhy: String = ""
    /// 여는 중 진행 문구(`step`).
    @Published var outsideControlStep: String = ""
    /// `used` — true 면 코드를 이미 썼으니 [새 코드] 가 필요하다.
    @Published var outsideControlUsed: Bool = false
    /// `note` — 집 와이파이에서는 아직 안 열릴 때의 안내 문구.
    @Published var outsideControlHint: String = ""
    @Published var outsideControlNote: String? = nil
    @Published var outsideControlBusy: Bool = false

    // MARK: - v0.3.15 빌드 32 · PC v0.10.15 — 일시정지 · 접속 기기 다루기 · 허용 작업
    /// 이 앱이 PC 에서 일시정지됐다(`/ws {"paused": true}` · `/state.paused`).
    /// 로그아웃·연결 끊김이 아니다 — 소켓·폴링을 그대로 두고 재개를 기다린다.
    @Published var pcPaused = false
    /// 접속 기기 다루기(보기만·일시정지·재개·끊기) 요청이 진행 중인 기기 id(두 번 눌러 두 번 보내지 않게).
    @Published var deviceActionBusyId: String? = nil
    /// 허용 작업 끄기(`POST /outside d=jobs_off`) 요청 진행 중.
    @Published var jobsBusy = false

    // 화면 확대(핀치 1~4배)
    @Published var zoomScale: CGFloat = 1.0
    @Published var zoomPan: CGPoint = .zero

    // 외부 TV 출력 / AVPlayer(HLS·파일 바로 재생)
    @Published var externalDisplayConnected = false
    /// v0.3.12 빌드 22 — TV 출력 방식(`둘 다` 기본 · `TV만` · `끄기`). `UserDefaults` `duckcast.externalOutputMode` 에 기억한다.
    @Published var externalOutputMode: ExternalOutputMode = .both
    /// v0.3.12 빌드 22 — `TV만` 모드에서 TV 로 보내느라 강제로 켠 마우스 패드인지(TV 가 끊기면 원래대로 돌린다).
    private var touchpadForcedByTV = false
    /// v0.3.12 빌드 22 — 지금 TV 가 아이패드 화면을 가져갔는지(`TV만` 모드로 연결됨).
    /// 이때만 아이패드 영상 판을 비우고「TV로 보내는 중」안내를 띄운다. `둘 다` 모드에서는 아이패드 화면을 그대로 둔다.
    var externalTakesOverIPad: Bool { externalDisplayConnected && externalOutputMode == .tvOnly }
    /// v0.3.12 빌드 21 — 지금 연결된 외부 디스플레이 씬 진단 1줄(연결 정보·화면 전환 카드에 표시).
    @Published var externalSceneDiagnostic: String = "외부 씬: 없음"
    @Published var mediaActive = false
    /// v0.3.9 — 영상 표면이 “도구 사이드바를 접어 줘”라고 두드리면 오른다(레터박스 여백 탭 · 제어 꺼짐 탭).
    @Published var sidebarCollapseTick = 0

    // 자동 키보드(PC 가 {"typing": true} 보내면 띄운다)
    @Published var autoKeyboardShowTick = 0
    @Published var autoKeyboardHideTick = 0

    // v0.3.12 — 링크 재생 모드 반복 설정(UserDefaults 에 기억).
    @Published var mediaRepeatMode: MediaRepeatMode = .off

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
    /// v0.3.9 — 다음 `connect()` 가 소켓을 열 때 PC 에 알릴 까닭(`start`/`retry`). connect() 가 한 번 쓰고 `start` 로 되돌린다.
    private var nextConnectWhy = "start"
    /// 이번 연결에서 소켓을 열 때 쓸 까닭(connect() 가 저장).
    private var connectWhy = "start"
    /// v0.3.9 — 백그라운드로 간 시각(복귀 `back` 판단용).
    private var backgroundedAt: Date?
    /// v0.3.11 빌드 18 · 클로드 #859 (규격 라) — 앱이 백그라운드에 있던 시간(초, 정수). 다음 소켓 오픈
    /// (`/ws?...&away=<초>`)에 한 번 실어 보내고 0 으로 되돌린다.
    private var pendingAwaySeconds: Int = 0
    /// 예약된 재연결을 새 연결·즉시 재접속으로 갈음할 때 오래된 예약이 깨어나지 않게 하는 번호.
    private var reconnectGeneration = 0
    /// v0.3.7 — `.connecting` 이 15초(밖 주소는 25초) 넘게 이어지면 타임아웃으로 보고 실패 화면으로 넘기는 작업.
    private var connectTimeoutWork: DispatchWorkItem?
    private static let connectTimeout: TimeInterval = 15
    private static let outsideConnectTimeout: TimeInterval = 25
    /// v0.3.7 빌드 13 · 클로드 #827 — 연결 시도 번호. connect()·fail()·disconnectInternal() 에서 올린다.
    /// 늦게 끝난 옛 startConnection 이 상태·소켓·재연결을 건드리지 못하게 한다.
    private var connectionGeneration = 0
    /// v0.3.7 빌드 13 · 클로드 #827 — 재연결이 2초 안에 안 붙으면 옛 정지 그림을 지우는 예약.
    private var delayedClearWork: DispatchWorkItem?
    private static let delayedClearDelay: TimeInterval = 2.0

    // MARK: - v0.3.8 (클로드 #837) — 유령 연결 감지 · 재연결 백오프 · 앱 재실행 수준 새로고침
    /// v0.3.8 — `/state` 요청이 아직 끝나지 않았으면 다음 2초 틱은 건너뛴다(요청이 쌓여 밀리던 문제).
    private var statePollInFlight = false
    private var statePollStartedAt: Date?
    /// v0.3.8 — `/state` 가 시간 초과로 연달아 실패한 횟수(3번이면 연결을 새로 맺는다).
    private var consecutiveStateTimeouts = 0
    /// v0.3.8 — 마지막으로 영상 조각(WebSocket 데이터)을 받은 시각. 5초 넘게 없으면 유령 연결로 보고 소켓을 새로 연다.
    private var lastFrameAt = Date()
    private let frameLock = NSLock()
    /// v0.3.8 — 조각이 안 와서 소켓을 새로 연 횟수. 세 번 이어지면 완전히 다시 연결한다.
    private var frameStallCount = 0
    private static let frameStallTimeout: TimeInterval = 5
    private static let frameStallMaxReopens = 3
    /// v0.3.8 — 통계(`{"t":"st"}`) 전송이 아직 끝나지 않았는지(5초마다 쌓이지 않게).
    private var statsSendInFlight = false
    /// v0.3.8 · 클로드 #837-1 — 집 연결도 밖처럼 1·2·4·8·15초 백오프로 최대 약 1분까지 다시 붙는다.
    private static let homeMaxReconnectAttempts = 7
    private var intentionalDisconnect = true
    private var frameCount = 0
    private var totalCount = 0
    private var lastCountPublished = Date.distantPast
    private var noticeWork: DispatchWorkItem?
    private var controlTask: Task<Void, Never>?
    /// v0.3.10 — [새로고침] 전에 켜 둔 제어 모드를 새 연결(새 로그인 토큰)에서도 되살린다.
    private var restoreControlWanted = false
    /// v0.3.10 · PC v0.10.8 (클로드 #851 규격 가) — `/view-link d=screen` 응답의 `generation`.
    /// 이 번호 이하의 낡은 `/state`(아직 media 로 보이는 것)가 늦게 와도 이전 영상으로 되돌아가지 않는다.
    private var screenSwitchGeneration: Int?
    /// v0.3.10 · 규격 나 — `vod.mending` 이 켜진 순간에만 안내를 한 번 띄운다.
    private var lastVodMending = false
    /// v0.3.13 빌드 25 — HLS 조각 목록이 `/state.duration` 보다 먼저 끝났다는 안내를 마지막으로 띄운 주소.
    /// (같은 주소에서 스톨 복구·반복으로 되풀이해 뜨지 않게 한 번만 안내한다.)
    private var lastEarlyEndNoticeKey = ""
    /// v0.3.13 빌드 26 · 클로드 #890 — PC 끄기 카운트다운을 마지막으로 받은 시각과 요청 표시들.
    private var shutdownLeftSyncedAt = Date()
    /// PC 끄기(`confirm=1`)를 보내고 시작됐는지 — 연결이 끊기면 재연결 대신 홈으로 돌아가는 판단에 쓴다.
    private var shutdownRequested = false
    /// confirm 답 직후 늦게 도착한 옛 `/state`(shutdown: null)가 시작한 카운트다운을 지우지 않게 하는 유예.
    private var shutdownGraceUntil = Date.distantPast
    /// `/state.shutdown.error` 를 마지막으로 안내한 문구(같은 문구 반복 스팸 방지).
    private var lastShutdownStateError = ""
    /// v0.3.13 빌드 26 · 클로드 #890 — 이번 연결에서 `/state` 를 한 번이라도 반영했는지.
    /// 처음 상태에 실려 온 지난 `privacy_info.off` 는 안내하지 않는다.
    private var hasAppliedPCState = false
    /// `/state.error` 를 마지막으로 안내한 문구(같은 문구 반복 스팸 방지).
    private var lastStateErrorNotice = ""
    /// v0.3.11 · 클로드 #854 — `/state` 맨 바깥 `generation` 의 마지막 값. PC 앱이 다시 켜져 0 부터 다시 시작하는 것을 감지한다.
    private var lastStateGeneration = -1
    /// v0.3.11 — 링크 재생(media)에 들어갈 때 켜져 있던 제어 모드를 기억했다가 화면 모드로 돌아오면 되살린다.
    private var mediaControlWanted = false
    private var bag = Set<AnyCancellable>()
    private var lastVodGeneration = -1
    private var hlsSuppressedURL: String?
    /// v0.3.3 — app 이 방금 시작한 링크(다음 `/state.play` 변경 때 그 영상의 주소로 확정).
    private var pendingPlayURL: String?
    /// 그 링크를 시작하기 전의 `/state.play` 번호(이보다 커진 상태가 오면 그 영상이 시작된 것).
    private var pendingBasePlayId = -1
    private var urlPlayId = -1
    private var urlByTitle: [String: String] = [:]
    /// v0.3.3 — `/vod-seek` 으로 PC 가 새 조각을 만들면 그 자리로 옮겨 가기 위한 값.
    private var pendingSeekTarget: Double?
    private var lastOpenedHLSURL: String?
    private var audioObservers: [NSObjectProtocol] = []
    private var statsTimer: Timer?
    private var hardwareObservers: [NSObjectProtocol] = []
    /// v0.3.4 — 밖 주소가 닫혔다는 안내를 한 번만 하기 위한 표시.
    private var outsideClosedHandled = false
    /// v0.3.6 (#803) — 밖 주소가 530·없는 주소로 연속 실패한 횟수(3번이면 주소가 닫힌 것으로 본다).
    private var outsideDeadStreak = 0
    /// v0.3.6 (#807-3) — PC 클립보드 번호(`/state.clips`·`{"clips":번호}`) 마지막 값과 받는 중 재요청 표시.
    private var lastClipsTick = -1
    private var clipNeedsRefresh = false
    /// 클립보드를 자동으로 처음 받을 때의 재시도 간격(5초)을 재기 위한 시각.
    private var lastClipboardAttemptAt = Date.distantPast
    /// v0.3.6 (#807-7) — `POST /outside d=state` 를 동시에 여러 번 부르지 않게 하는 표시.
    private var outsideStateFetching = false
    /// v0.3.12 — 따로 받는 클립보드 이미지를 이미 받는 중인지.
    private var clipImageLoading = Set<String>()
    /// v0.3.6 · #812 — 여는 중→꺼짐 전환에서 실패 까닭(`error`)을 받으려고 부른 요청이 이미 묻는 중이면
    /// 그 답이 끝난 뒤 한 번 더 묻도록 남겨 두는 표시.
    private var outsideStateRefreshPending = false
    private var lastOutsideStateFetchAt = Date.distantPast
    /// 밖에서 쓰기 남은 시간을 받은 시각(화면 카운트다운 계산용).
    private var outsideControlSyncedAt = Date()
    /// v0.3.6 · #809 — `phase == opening` 동안 `POST /outside d=state` 를 2초마다 묻는 타이머.
    private var outsidePhaseTimer: Timer?
    /// v0.3.6 (#803) — 마지막 연결이 밖 주소였는지. 이 값이 참일 때만 앱을 켜면 자동으로 밖 연결을 시도한다.
    private static let lastConnectionOutsideKey = "duckcast.lastConnectionOutside"
    /// v0.3.12 빌드 20 — 앱 전체 백그라운드/복귀 알림(AppDelegate) 관찰자.
    private var appLifecycleObservers: [NSObjectProtocol] = []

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
        // v0.3.10 — 디코더 복구가 잦아지면 소켓을 새로 열어 키프레임부터 깨끗이 받는다.
        player.onNeedsReopen = { [weak self] in
            guard let self = self, !self.intentionalDisconnect, self.status.isConnected,
                  self.connection != nil, self.pcState.mode != "media" else { return }
            self.reopenSocketAfterRestart(why: "frames")
        }
        // v0.3.10 — 링크 영상이 스톨로 두 번째 자동 복구에 들어가면 PC 에도 지금 자리부터 다시 만들어 달라고 알린다.
        mediaPlayer.onStallNudge = { [weak self] in
            guard let self = self, self.connection != nil, self.pcState.mode == "media", !self.uiLocked else { return }
            let absolute = self.pcState.vodStart + self.mediaPlayer.currentTime
            self.mediaPlayer.isLoading = true
            self.seekVod(to: absolute)
            self.pollStateBurst()
        }
        mediaPlayer.$isActive
            .receive(on: RunLoop.main)
            .sink { [weak self] active in
                self?.mediaActive = active
                // v0.3.12 — 링크 영상 재생/AirPlay 상태가 바뀌면 외부 TV 창을 잠시 내리거나 다시 붙인다.
                self?.externalDisplay.mediaStateChanged()
            }
            .store(in: &bag)
        mediaPlayer.$isExternalPlaybackActive
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.externalDisplay.mediaStateChanged() }
            .store(in: &bag)
        // v0.3.12 — 영상이 끝나면 반복 설정에 따라 다시 틀거나 다음 곡으로 넘긴다.
        mediaPlayer.onPlaybackEnded = { [weak self] in
            guard let self = self else { return }
            if Thread.isMainThread { self.mediaPlaybackEnded() } else { DispatchQueue.main.async { self.mediaPlaybackEnded() } }
        }
        // v0.3.13 빌드 25 — 링크 영상이 PC 가 알려 준 전체 길이보다 먼저 끝났을 때(조각 목록이 짧음) 한 번만 안내한다.
        mediaPlayer.onPlaybackEndedEarly = { [weak self] endedAt, stated in
            guard let self = self else { return }
            let key = self.pcState.vodHLS
            guard key != self.lastEarlyEndNoticeKey else { return }
            self.lastEarlyEndNoticeKey = key
            self.showNotice("영상이 \(MediaPlayerOverlay.clock(endedAt))에서 끝났어요 · PC가 보낸 전체 길이는 \(MediaPlayerOverlay.clock(stated))예요")
        }
        // v0.3.4 — 저장해 둔 영상 모드·가상키보드 설정.
        if let saved = UserDefaults.standard.string(forKey: "duckcast.stream.mode"),
           let mode = StreamMode(rawValue: saved) {
            streamMode = mode
        }
        if let repeatSaved = UserDefaults.standard.string(forKey: "duckcast.media.repeatMode"),
           let repeatMode = MediaRepeatMode(rawValue: repeatSaved) {
            mediaRepeatMode = repeatMode
        }
        // v0.3.13 — 저장해 둔 `duckcast.virtualKeyboardOff` 는 더 이상 쓰지 않는다(버튼 제거 ·
        // 블루투스 키보드가 붙어 있으면 `hardwareKeyboardConnected` 로 자동으로 꺼진다).
        // v0.3.12 빌드 22 — 저장해 둔 TV 출력 방식(기본 `둘 다`).
        if let outputSaved = UserDefaults.standard.string(forKey: "duckcast.externalOutputMode"),
           let outputMode = ExternalOutputMode(rawValue: outputSaved) {
            externalOutputMode = outputMode
        }
        player.setMode(streamMode)
        // v0.3.14 — 저장해 둔 `최근 재생`(최대 5개)을 읽는다.
        loadRecentPlayed()
        externalDisplay.start(session: self)
        installAudioObservers()
        installHardwareKeyboardObservers()
        installAppLifecycleObservers()
    }

    deinit {
        for observer in audioObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in hardwareObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        for observer in appLifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        chatTimer?.invalidate()
        chatTimer = nil
    }

    /// v0.3.12 빌드 20 — 잠금·다른 앱 전환(백그라운드)과 복귀 알림을 받는다.
    /// RootView 의 `scenePhase` 와 함께 받는다 — `handleAppBackground/handleAppActive` 는 여러 번 불려도 안전하다.
    private func installAppLifecycleObservers() {
        let center = NotificationCenter.default
        appLifecycleObservers.append(center.addObserver(forName: AppDelegate.didEnterBackgroundNotification,
                                                        object: nil, queue: .main) { [weak self] _ in
            self?.handleAppBackground()
        })
        appLifecycleObservers.append(center.addObserver(forName: AppDelegate.willEnterForegroundNotification,
                                                        object: nil, queue: .main) { [weak self] _ in
            self?.handleAppActive()
        })
    }

    // MARK: - v0.3.4 설정 · 블루투스 키보드

    /// 가상키보드를 끌지 — v0.3.13 부터는 **블루투스 키보드가 붙어 있을 때만** 자동으로 끈다.
    /// (`가상키보드 끄기/켜기` 버튼은 UI 에서 완전히 없앴다. 분리되면 기본 동작으로 돌아간다.)
    var suppressVirtualKeyboard: Bool { hardwareKeyboardConnected }

    func setStreamMode(_ newMode: StreamMode) {
        guard streamMode != newMode else { return }
        streamMode = newMode
        UserDefaults.standard.set(newMode.rawValue, forKey: "duckcast.stream.mode")
        player.setMode(newMode)
        if status.isConnected && pcState.mode != "media" {
            // PC 가 보는 기기마다 모드를 정하므로 소켓을 새 모드로 다시 붙인다.
            reopenSocketAfterRestart(why: "mode")
        }
        showNotice(newMode == .smooth ? "부드러운 영상 모드로 바꿨어요" : "즉각 모드로 바꿨어요")
    }

    private func installHardwareKeyboardObservers() {
        refreshHardwareKeyboard()
        let center = NotificationCenter.default
        hardwareObservers.append(center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            self?.refreshHardwareKeyboard()
        })
        hardwareObservers.append(center.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.refreshHardwareKeyboard(forceDisconnected: true)
        })
        // v0.3.12 빌드 21 — 백그라운드에 다녀와도 블루투스 키보드 연결을 다시 본다.
        hardwareObservers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshHardwareKeyboard()
        })
    }

    /// v0.3.12 빌드 21 — 하드웨어 키가 한 번이라도 실제로 들어오면 `hardwareKeySeen` 으로 기억한다.
    /// (`GCKeyboard.coalesced` 가 블루투스 키보드를 늦게 보거나 못 잡아도 키가 쳐지게)
    private var hardwareKeySeen = false

    private func refreshHardwareKeyboard(forceDisconnected: Bool = false) {
        if forceDisconnected { hardwareKeySeen = false }
        let connected = GCKeyboard.coalesced != nil || hardwareKeySeen
        if hardwareKeyboardConnected != connected { hardwareKeyboardConnected = connected }
    }

    /// v0.3.12 빌드 21 — 하드웨어 키 수신 칸에서 키가 들어왔을 때 부른다.
    func noteHardwareKeySeen() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if !self.hardwareKeySeen { self.hardwareKeySeen = true }
            if !self.hardwareKeyboardConnected { self.hardwareKeyboardConnected = true }
        }
    }

    /// PC 입력칸을 눌러 받은 기존 글을 지우고 빈 입력바로 연다(수동으로 [키보드 열기] 를 눌렀을 때).
    func clearTypingPrefill() {
        typingPrefill = nil
        typingPromptTick += 1
    }

    /// v0.3.3 — 오디오 세션 중단(전화·시리 등)·출력 경로 변경(에어팟·스피커) 복구.
    private func installAudioObservers() {
        let center = NotificationCenter.default
        audioObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                                object: nil, queue: .main) { [weak self] note in
            self?.handleAudioInterruption(note)
        })
        audioObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                object: nil, queue: .main) { [weak self] note in
            self?.handleAudioRouteChange(note)
        })
    }

    private func handleAudioInterruption(_ note: Notification) {
        guard !intentionalDisconnect, connection != nil else { return }
        let raw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue ?? 0
        guard let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            return
        }
        // .ended — 오디오 세션을 다시 켜고, 소리 렌더러를 새로 채우고, 소켓으로 새 키프레임부터 받는다.
        configureAudioSession()
        player.recoverAudio()
        if status.isConnected {
            reopenSocketAfterRestart(why: "audio")
        }
    }

    private func handleAudioRouteChange(_ note: Notification) {
        guard !intentionalDisconnect, connection != nil else { return }
        let raw = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue ?? 0
        guard let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        // v0.3.4 (#767 P2) — 새 기기 연결·뽑힘에서만 다시 잡는다. categoryChange 까지 받으면 다시 잡기가 알림을 또 불러 고리가 생긴다.
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable:
            configureAudioSession()
            player.recoverAudio()
        default:
            break
        }
    }

    // MARK: - 연결 / 끊기

    func connect(_ connection: DuckConnection) {
        // v0.3.7 · PC v0.10.5 (규격 다) — 다른 주소로 옮길 때, 옛 연결이 /state.api.leave == 1 이면 자리를 바로 비운다.
        // (같은 주소로의 재시도에는 보내지 않는다 — 늦게 도착한 /leave 가 새 자리를 풀어 버리지 않게.)
        if let previous = self.connection, previous.id != connection.id {
            // v0.3.7 빌드 13 · 클로드 #827 — 옛 연결과 새 연결의 token 이 같으면(밖 연결 이어 하기) 보내지 않는다.
            leaveCurrentSeatIfNeeded(skipIfTokenMatches: connection.token)
            // v0.3.10 — 다른 곳으로 옮기면 새로고침 제어 복원은 하지 않는다.
            restoreControlWanted = false
        }
        disconnectInternal(resetPlayer: true)
        // v0.3.7 빌드 13 · 클로드 #827 — 이번 시도 번호. 번호가 달라진 옛 startConnection 의 결과는 버린다.
        connectionGeneration += 1
        let generation = connectionGeneration
        // v0.3.5 (#801-5) — 집 안 PC 로 연결해도 저장해 둔 밖 주소 세션(token)은 지우지 않는다.
        // 새 밖 주소 코드로 들어갈 때만(일회용 코드, token 없음) 예전에 기억한 밖 세션을 지운다.
        if connection.isOutside && (connection.token ?? "").isEmpty {
            OutsideSessionStore.clear()
        }
        // v0.3.6 (#803) — 앱을 다시 켰을 때 자동으로 밖 연결을 시도할지는 '마지막 연결이 밖이었는지'로 정한다.
        UserDefaults.standard.set(connection.isOutside, forKey: DuckCastSession.lastConnectionOutsideKey)
        self.connectWhy = nextConnectWhy
        self.nextConnectWhy = "start"
        self.connection = connection
        self.status = .connecting
        self.pcState = PCState()
        self.hasAppliedPCState = false
        self.lastStateErrorNotice = ""
        self.lastShutdownStateError = ""
        self.shutdownRequested = false
        self.shutdownGraceUntil = Date.distantPast
        self.shutdownLeft = 0
        self.shutdownLeftSyncedAt = Date()
        self.secretCurrentURL = nil
        self.secretCurrentDisplay = ""
        self.outsideClosedHandled = false
        self.windowMax = 2
        self.selectedWindowIDs = []
        self.soundWindowID = nil
        self.typingPrefill = nil
        self.typingPromptTick += 1
        self.player.setMode(streamMode)
        self.player.setOutside(connection.isOutside)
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
        self.uiLocked = false
        self.mediaControlWanted = false
        self.lastStateGeneration = -1
        self.clipItems = []
        self.clipTexts = []
        self.clipTextData = [:]
        self.clipImages = []
        self.clipImageThumbs = [:]
        self.clipImageLoading.removeAll()
        self.clipOn = false
        self.clipLoaded = false
        self.clipLoading = false
        self.clipError = nil
        self.clipNeedsRefresh = false
        self.lastClipsTick = -1
        self.lastClipboardAttemptAt = Date.distantPast
        self.outsideControlPhase = "off"
        self.outsideControlLeft = 0
        self.outsideControlMost = 0
        self.outsideControlAddress = ""
        self.outsideControlCode = ""
        self.outsideControlLink = ""
        self.outsideControlCan = false
        self.outsideControlWhy = ""
        self.outsideControlStep = ""
        self.outsideControlUsed = false
        self.outsideControlHint = ""
        self.outsideControlNote = nil
        self.outsideControlBusy = false
        self.outsideStateFetching = false
        self.outsideStateRefreshPending = false
        self.lastOutsideStateFetchAt = Date.distantPast
        self.outsideControlSyncedAt = Date()
        self.stopOutsidePhasePolling()
        self.outsideDeadStreak = 0
        self.pcPaused = false
        self.deviceActionBusyId = nil
        self.jobsBusy = false
        self.linkDraft = ""
        self.currentPlayURL = ""
        self.pendingPlayURL = nil
        self.pendingBasePlayId = -1
        self.urlPlayId = -1
        self.urlByTitle = [:]
        self.pendingSeekTarget = nil
        self.lastOpenedHLSURL = nil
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
        self.screenSwitchGeneration = nil
        self.lastVodMending = false
        // v0.3.8 — 폴링·조각 감시·통계 전송 상태를 처음으로 돌린다.
        self.statePollInFlight = false
        self.statePollStartedAt = nil
        self.consecutiveStateTimeouts = 0
        self.frameStallCount = 0
        self.touchFrameClock()
        self.statsSendInFlight = false
        self.autoKeyboardShowTick = 0
        self.autoKeyboardHideTick = 0
        configureAudioSession()
        UIApplication.shared.isIdleTimerDisabled = true
        startPolling()
        // v0.3.7 — 15초(밖 주소는 25초) 안에 .connecting 이 끝나지 않으면 까닭과 [다시 시도] 버튼이 있는 실패 화면으로 넘긴다.
        scheduleConnectTimeout(connectionID: connection.id, generation: generation, isOutside: connection.isOutside)
        Task { [weak self] in
            await self?.startConnection(connection, generation: generation)
        }
    }

    /// v0.3.5 (#801-5) — `clearOutsideSession` 이 false 면 키체인의 밖 주소 token 을 남겨 둔다
    /// (실패 화면의 돌아가기 → 첫 화면의 [밖 연결 이어 하기] 로 바로 다시 붙는다).
    func disconnect(requestScan: Bool = false, clearOutsideSession: Bool = true) {
        let shouldScan = requestScan
        // v0.3.10 — 사용자가 직접 끊으면 제어 복원 예약도 버린다.
        restoreControlWanted = false
        // v0.3.7 · PC v0.10.5 (규격 다) — [연결 끊기] 를 누르면 POST /leave 로 자리를 바로 비운다.
        leaveCurrentSeatIfNeeded()
        // 사용자가 [연결 끊기] 로 직접 끊으면 기억한 밖 주소 세션도 지운다(다음 실행에 자동으로 안 붙게).
        if clearOutsideSession {
            OutsideSessionStore.clear()
        }
        disconnectInternal(resetPlayer: true)
        connection = nil
        status = .idle
        pcState = PCState()
        hasAppliedPCState = false
        lastStateErrorNotice = ""
        lastShutdownStateError = ""
        shutdownRequested = false
        shutdownGraceUntil = Date.distantPast
        shutdownLeft = 0
        shutdownLeftSyncedAt = Date()
        secretCurrentURL = nil
        secretCurrentDisplay = ""
        outsideClosedHandled = false
        windowMax = 2
        selectedWindowIDs = []
        soundWindowID = nil
        typingPrefill = nil
        typingPromptTick += 1
        videoSize = .zero
        hasAudio = false
        windows = []
        windowsLoaded = false
        controlEnabled = false
        controlPending = false
        controlStatusText = nil
        rightClickMode = false
        uiLocked = false
        mediaControlWanted = false
        lastStateGeneration = -1
        clipItems = []
        clipTexts = []
        clipTextData = [:]
        clipImages = []
        clipImageThumbs = [:]
        clipImageLoading.removeAll()
        clipOn = false
        clipLoaded = false
        clipLoading = false
        clipError = nil
        clipNeedsRefresh = false
        lastClipsTick = -1
        lastClipboardAttemptAt = Date.distantPast
        outsideControlPhase = "off"
        outsideControlLeft = 0
        outsideControlMost = 0
        outsideControlAddress = ""
        outsideControlCode = ""
        outsideControlLink = ""
        outsideControlCan = false
        outsideControlWhy = ""
        outsideControlStep = ""
        outsideControlUsed = false
        outsideControlHint = ""
        outsideControlNote = nil
        outsideControlBusy = false
        outsideStateFetching = false
        outsideStateRefreshPending = false
        lastOutsideStateFetchAt = Date.distantPast
        outsideControlSyncedAt = Date()
        stopOutsidePhasePolling()
        outsideDeadStreak = 0
        pcPaused = false
        deviceActionBusyId = nil
        jobsBusy = false
        currentPlayURL = ""
        pendingPlayURL = nil
        pendingBasePlayId = -1
        urlPlayId = -1
        pendingSeekTarget = nil
        lastOpenedHLSURL = nil
        cursorPoint = CGPoint(x: 0.5, y: 0.5)
        receivedFPS = 0
        totalFragments = 0
        underrunCount = 0
        bufferTargetMS = 0
        mediaPlayer.stop()
        resetZoom()
        hlsSuppressedURL = nil
        screenSwitchGeneration = nil
        lastVodMending = false
        lastVodGeneration = -1
        self.requestScan = shouldScan
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func retry() {
        guard connection != nil else { return }
        // v0.3.8 — [다시 시도]는 앱을 껐다 켠 것과 같게 남은 상태를 모두 버리고 새로 붙는다.
        nextConnectWhy = "retry"
        hardReconnect()
    }

    // MARK: - v0.3.8 — 앱 재실행 수준 새로고침(hardReconnect)

    /// [새로고침]·[다시 시도]·유령 연결 탈출 — 남아 있는 것(소켓·URLSession·타이머·캐시·token·pageId·
    /// AVPlayer·StreamPlayer 버퍼)을 모두 버리고 처음부터 다시 연결한다. 앱을 껐다 켠 것과 같은 상태다.
    func hardReconnect(reason: String? = nil) {
        guard let connection = connection else { return }
        if nextConnectWhy == "start" { nextConnectWhy = "retry" }
        // v0.3.10 — 새로고침 전에 켜 둔 제어 모드는 새 연결에서도 되살린다(PC 가 거부한 경우는 예외).
        if controlEnabled && !controlPending { restoreControlWanted = true }
        resetStaleState()
        connect(connection)
        if let reason = reason, !reason.isEmpty { showNotice(reason) }
    }

    private func resetStaleState() {
        cancelConnectTimeout()
        cancelDelayedClearDisplay()
        stopPolling()
        stopOutsidePhasePolling()
        reconnectScheduled = false
        reconnectAttempt = 0
        reconnectGeneration += 1
        noticeWork?.cancel()
        noticeWork = nil
        notice = nil
        controlTask?.cancel()
        controlTask = nil
        controlPending = false
        // v0.3.14 — 새 연결에서는 PC 단축키 해제 표시도 초기화.
        controlRevokedByPCKey = false
        lastControlOffNo = nil
        // v0.3.15 빌드 32 — 새로 붙을 때는 일시정지 표시도 초기화한다(/state·/ws 로 다시 받는다).
        pcPaused = false
        deviceActionBusyId = nil
        jobsBusy = false
        stopChatPolling(clear: true)
        statePollInFlight = false
        statePollStartedAt = nil
        consecutiveStateTimeouts = 0
        frameStallCount = 0
        statsSendInFlight = false
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
        token = nil
        // 공용 URLSession 을 통째로 버리고 새로 만든다(DNS·연결·캐시·반쯤 죽은 소켓 정리).
        DuckCastAPI.resetNetworkStack()
        // 영상(HLS·파일) 플레이어와 AVPlayer 자체를 새로 만든다(실패한 아이템·AirPlay 경로가 남지 않게).
        mediaPlayer.hardReset()
        player.reset()
        pageId = DuckConnection.makePageId()
        // v0.3.11 — 새로고침(앱 재실행 수준)에서는 화면 전환 가드도 확실히 푼다(클로드 #854).
        screenSwitchGeneration = nil
        lastStateGeneration = -1
        touchFrameClock()
    }

    // MARK: - v0.3.7 · PC v0.10.5 — 자리 비우기(/leave) · .connecting 15초 타임아웃

    /// v0.3.7 · PC v0.10.5 (규격 다) — `/state.api.leave == 1` 인 PC 에서 [연결 끊기]·다른 주소로 옮길 때
    /// `POST /leave` 로 자리를 바로 비운다. 실패해도 조용히 무시한다(fire-and-forget).
    private func leaveCurrentSeatIfNeeded(skipIfTokenMatches newToken: String? = nil) {
        guard pcState.hasLeaveAPI, let connection = connection else { return }
        let token = self.token ?? connection.token
        // v0.3.7 빌드 13 · 클로드 #827 — 옛 연결과 새 연결의 token 이 같으면 보내지 않는다.
        // 밖 연결을 이어 할 때 늦게 도착한 /leave 가 새 소켓을 끊게 하지 않게.
        if let token = token, !token.isEmpty, let newToken = newToken, token == newToken { return }
        Task { await DuckCastAPI.leave(connection: connection, token: token) }
    }

    /// v0.3.7 — `.connecting` 이 15초(밖 주소는 25초) 넘게 이어지면 타임아웃으로 보고 까닭과 [다시 시도] 버튼이 있는 실패 화면으로 넘긴다.
    private func scheduleConnectTimeout(connectionID: UUID, generation: Int, isOutside: Bool) {
        cancelConnectTimeout()
        let timeout = isOutside ? DuckCastSession.outsideConnectTimeout : DuckCastSession.connectTimeout
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.intentionalDisconnect,
                  self.connection?.id == connectionID, self.connectionGeneration == generation else { return }
            guard case .connecting = self.status else { return }
            let message: String
            if isOutside {
                message = "PC에서 응답이 없어요. \(Int(timeout))초 안에 연결되지 않았어요. PC 덕캐스트가 켜져 있는지, 인터넷 연결을 확인한 뒤 다시 시도해 주세요."
            } else {
                message = "PC에서 응답이 없어요. \(Int(timeout))초 안에 연결되지 않았어요. PC 덕캐스트가 켜져 있는지, 같은 와이파이인지 확인한 뒤 다시 시도해 주세요."
            }
            self.fail(message)
        }
        connectTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func cancelConnectTimeout() {
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
    }

    /// v0.3.7 빌드 13 · 클로드 #827 — 1초 만에 다시 붙는 짧은 끊김에 화면이 검게 깜빡이지 않도록
    /// 재연결 중이면 2초 뒤에 옛 정지 그림을 지운다. 그 안에 다시 붙으면(cancelDelayedClearDisplay) 지우지 않는다.
    private func scheduleDelayedClearDisplay() {
        delayedClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.delayedClearWork = nil
            guard !self.intentionalDisconnect, case .reconnecting = self.status else { return }
            self.player.clearDisplay()
        }
        delayedClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DuckCastSession.delayedClearDelay, execute: work)
    }

    private func cancelDelayedClearDisplay() {
        delayedClearWork?.cancel()
        delayedClearWork = nil
    }

    private func disconnectInternal(resetPlayer: Bool) {
        intentionalDisconnect = true
        connectionGeneration += 1
        cancelConnectTimeout()
        cancelDelayedClearDisplay()
        stopPolling()
        stopOutsidePhasePolling()
        reconnectScheduled = false
        reconnectAttempt = 0
        reconnectGeneration += 1
        noticeWork?.cancel()
        noticeWork = nil
        notice = nil
        controlTask?.cancel()
        controlTask = nil
        controlPending = false
        // v0.3.14 — 연결을 끊으면 PC 단축키 해제 표시도 초기화.
        controlRevokedByPCKey = false
        lastControlOffNo = nil
        pcPaused = false
        deviceActionBusyId = nil
        jobsBusy = false
        stopChatPolling(clear: true)
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
        token = nil
        // v0.3.8 — 폴링·조각 감시·통계 상태도 비운다.
        statePollInFlight = false
        statePollStartedAt = nil
        consecutiveStateTimeouts = 0
        frameStallCount = 0
        statsSendInFlight = false
        if resetPlayer {
            player.reset()
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            // v0.3.11 — `.allowAirPlay` 를 뺐다(옵션 없음). 이 옵션이 있으면 AirPlay 를 고를 때 영상이 아니라
            // 시스템 소리 출력만 TV 로 보내져 LG TV 가 거대한 🎵(00:00 / -00:00)로 대기했다(IMG_2548·2549).
            // 링크 영상의 AirPlay 는 AVPlayer 외부 재생(`allowsExternalPlayback`)이 맡는다.
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            // 소리 설정 실패는 조용히 넘어간다(영상은 계속).
        }
    }

    // MARK: - 로그인 + 상태 + WebSocket 열기

    private func startConnection(_ connection: DuckConnection, generation: Int) async {
        do {
            let token: String?
            if connection.isOutside {
                if let saved = connection.token, !saved.isEmpty {
                    // v0.3.4 (#787) — 이미 들어간 밖 주소. 저장해 둔 token 으로 로그인 없이 다시 붙는다.
                    token = saved
                } else {
                    let entered = try await DuckCastAPI.outsideEnter(connection: connection)
                    token = entered.token
                    // v0.3.4 (#787) — 주소와 token 은 키체인(ThisDeviceOnly)에만 둔다(최근 연결 목록에는 안 남김).
                    OutsideSessionStore.save(host: connection.host, token: entered.token,
                                             left: entered.left, most: entered.most)
                    // v0.3.5 (#801-3) — /outside/enter 가 되자마자 token 을 connection 에 넣어 둔다.
                    // 이어지는 /state 가 실패해 다시 시도해도 이미 쓴 일회용 코드를 또 보내지 않게.
                    // v0.3.7 빌드 13 · 클로드 #827 — 이 token 저장은 시도 번호가 달라도 그대로 둔다(일회용 코드).
                    await MainActor.run { [weak self] in
                        guard let self = self, self.connection?.id == connection.id else { return }
                        self.connection?.token = entered.token
                    }
                }
            } else {
                token = try await DuckCastAPI.login(connection: connection)
            }
            let state = try await DuckCastAPI.fetchState(connection: connection, token: token,
                                                         query: currentStateQuery())
            DispatchQueue.main.async { [weak self] in
                // v0.3.7 빌드 13 · 클로드 #827 — 그사이 connect()·fail() 로 시도 번호가 바뀌었으면 아무것도 하지 않는다.
                guard let self = self, !self.intentionalDisconnect,
                      self.connection?.id == connection.id, self.connectionGeneration == generation else { return }
                self.outsideDeadStreak = 0
                self.token = token
                if connection.isOutside { self.connection?.token = token }
                self.cancelDelayedClearDisplay()
                // v0.3.11 — 자동 재연결(PC 앱 재시작 포함)에서도 화면 전환 가드를 확실히 푼다(클로드 #854).
                // PC 가 다시 켜지면 generation 이 0 부터 다시 시작해 옛 가드가 새 영상을 계속 막는다.
                if self.reconnectAttempt > 0 {
                    self.screenSwitchGeneration = nil
                    self.lastStateGeneration = -1
                }
                // v0.3.11 — 바로 뒤에 openSocket 이 이어지므로 여기서 소켓을 두 번 열지 않는다(0초 닫음 → restart 이중 열림 방지).
                self.applyState(state, allowSocketReopen: false)
                let why = self.reconnectAttempt > 0 ? "retry" : self.connectWhy
                self.openSocket(connection: self.connection ?? connection, token: token, why: why)
            }
        } catch {
            DispatchQueue.main.async { [weak self] in
                // v0.3.7 빌드 13 · 클로드 #827 — 시도 번호가 바뀐 옛 시도는 실패 처리(재연결·.failed)도 하지 않는다.
                guard let self = self, !self.intentionalDisconnect,
                      self.connection?.id == connection.id, self.connectionGeneration == generation else { return }
                if connection.isOutside {
                    if DuckCastSession.isOutsideClosed(error) {
                        self.handleOutsideClosed((error as? DuckCastAPIError)?.errorDescription, connectionID: connection.id)
                        return
                    }
                    // v0.3.6 (#803) — 밖 주소가 닫히면 410 대신 530(터널 끊김)이나 '없는 주소'(DNS)가 온다.
                    // 그런 응답이 3번 이어지면 주소가 닫힌 것으로 보고 안내한다(15초마다 끝없이 두드리지 않게).
                    if DuckCastSession.isOutsideDeadError(error) {
                        self.outsideDeadStreak += 1
                        if self.outsideDeadStreak >= 3 {
                            self.handleOutsideClosed("주소가 닫힌 것 같아요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.",
                                                    connectionID: connection.id)
                            return
                        }
                    } else {
                        self.outsideDeadStreak = 0
                    }
                }
                self.handleConnectFailure(error)
            }
        }
    }

    /// v0.3.6 (#803) — 밖 주소가 닫혔을 때 오는 응답: Cloudflare 530(터널 끊김) 또는 호스트를 못 찾음(DNS).
    private static func isOutsideDeadError(_ error: Error) -> Bool {
        guard let api = error as? DuckCastAPIError else { return false }
        switch api {
        case .hostNotFound:
            return true
        case .http(let code, _):
            return code == 530
        default:
            return false
        }
    }

    /// v0.3.4 — 밖 주소가 닫혔거나(410) token 이 만료됐다(401·시간 다 됨).
    private static func isOutsideClosed(_ error: Error) -> Bool {
        guard let api = error as? DuckCastAPIError else { return false }
        switch api {
        case .outsideClosed:
            return true
        case .http(let code, _):
            return code == 401 || code == 410
        default:
            return false
        }
    }

    /// v0.3.4 (#787) — 밖 주소가 끝나면 키체인의 주소·token 을 바로 지우고 안내한다.
    private func handleOutsideClosed(_ message: String? = nil, connectionID: UUID? = nil) {
        if let connectionID = connectionID, connection?.id != connectionID, connection != nil { return }
        guard !outsideClosedHandled else { return }
        outsideClosedHandled = true
        OutsideSessionStore.clear()
        connection?.token = nil
        fail(message ?? "밖 주소가 닫혔어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
    }

    private func handleConnectFailure(_ error: Error) {
        // v0.3.13 빌드 26 · 클로드 #890 — PC 끄기가 시작된 뒤(카운트다운 끝·끄는 중) 연결이 끊기면
        // 다시 붙으려 하지 않고 홈으로 돌아간다(PC 가 실제로 꺼진 것).
        if shutdownIsGoing {
            finishShutdownToHome()
            return
        }
        let message = DuckCastSession.describe(error)
        if let apiError = error as? DuckCastAPIError {
            switch apiError {
            case .pinIncorrect, .badURL, .outsideClosed, .outsideDenied:
                fail(message)
                return
            case .denied:
                // full·kicked·wrong_pin 등 PC 가 알려 준 까닭을 그대로 보여 준다.
                fail(message)
                return
            case .http(let code, _) where code == 401 || code == 403 || code == 410 || code == 429:
                fail(message)
                return
            default:
                break
            }
        }
        // v0.3.5 (#801-4) — 밖 주소는 횟수로 포기하지 않고 남은 시간이 다 될 때까지 다시 시도한다.
        // v0.3.8 · 클로드 #837-1 — 집도 4번(약 7초) 만에 포기하지 않고 더 오래 다시 붙는다(1·2·4·8·15초 백오프).
        if connection?.isOutside != true && reconnectAttempt >= DuckCastSession.homeMaxReconnectAttempts {
            fail(message)
        } else {
            scheduleReconnect(message: message)
        }
    }

    private func scheduleReconnect(message: String) {
        guard !intentionalDisconnect, !reconnectScheduled, let connection = connection else { return }
        // v0.3.13 빌드 26 · 클로드 #890 — PC 끄기를 시작한 뒤 연결이 끊기면 재연결을 포기하고 홈으로 돌아간다.
        // (카운트다운 중의 잠깐 끊김은 평소처럼 다시 붙어 본다 — PC 가 아직 안 꺼졌을 수 있다.)
        if shutdownIsGoing {
            finishShutdownToHome()
            return
        }
        // v0.3.12 — 연결이 끊겼다가 자동으로 다시 붙을 때도 켜 둔 제어 모드를 기억했다가 되살린다.
        // (실기 제보: "연결 끊겼다가 다시 연결되면 꺼지나보네")
        if controlEnabled && !controlPending { restoreControlWanted = true }
        cancelConnectTimeout()
        // v0.3.7 빌드 13 · 클로드 #827 — 끊긴 뒤 재연결하는 동안 옛 정지 그림을 2초 뒤에 지운다(그 안에 붙으면 취소).
        scheduleDelayedClearDisplay()
        let outside = connection.isOutside
        if outside {
            // v0.3.5 (#801-4) — 밖 주소는 남은 유효시간이 다 되면 포기한다(그 전까지는 계속 다시 붙는다).
            if let saved = OutsideSessionStore.load(), saved.remaining <= 0 {
                handleOutsideClosed("밖 주소 시간이 다 됐어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
                return
            }
        } else if reconnectAttempt >= DuckCastSession.homeMaxReconnectAttempts {
            fail(message)
            return
        }
        reconnectScheduled = true
        reconnectAttempt += 1
        reconnectGeneration += 1
        let generation = reconnectGeneration
        let connectionGen = connectionGeneration
        let attempt = reconnectAttempt
        status = .reconnecting(attempt)
        lastErrorHint = message
        // v0.3.8 · 클로드 #837-1 — 집·밖 모두 1·2·4·8초, 그 뒤 15초마다.
        // (예전 집은 0.7초씩 4번, 대기만 합쳐 약 7초 만에 실패 화면으로 넘어갔다.)
        let delay: TimeInterval
        switch attempt {
        case 1: delay = 1
        case 2: delay = 2
        case 3: delay = 4
        case 4: delay = 8
        default: delay = 15
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, !self.intentionalDisconnect, self.connection == connection,
                  self.reconnectGeneration == generation,
                  self.connectionGeneration == connectionGen else { return }
            self.reconnectScheduled = false
            Task { await self.startConnection(connection, generation: connectionGen) }
        }
    }

    private func fail(_ message: String) {
        // v0.3.13 빌드 26 · 클로드 #890 — PC 끄기 요청 뒤 끝내 연결이 돌아오지 않으면 실패 화면 대신 홈으로.
        if shutdownRequested {
            finishShutdownToHome()
            return
        }
        reconnectScheduled = false
        reconnectGeneration += 1
        restoreControlWanted = false
        mediaControlWanted = false
        // v0.3.7 빌드 13 · 클로드 #827 — 실패 처리로 시도 번호를 올려, 늦게 끝난 startConnection 이 이어지지 않게 한다.
        connectionGeneration += 1
        cancelConnectTimeout()
        cancelDelayedClearDisplay()
        // v0.3.8 — 폴링·조각 감시·통계 전송 상태도 비운다.
        statePollInFlight = false
        statePollStartedAt = nil
        consecutiveStateTimeouts = 0
        frameStallCount = 0
        statsSendInFlight = false
        // v0.3.7 — 실패 화면 뒤에 옛 정지 그림이 남지 않게 화면을 비운다.
        player.clearDisplay()
        status = .failed(message)
        stopPolling()
        stopOutsidePhasePolling()
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// v0.3.9 · PC v0.10.7 (클로드 #842) — `why`: 소켓을 새로 여는 까닭(`start`·`retry`·`restart`·`mode`·`frames`·`state`·`audio`·`media`·`back`).
    private func openSocket(connection: DuckConnection, token: String?, why: String = "start") {
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsSession?.invalidateAndCancel()
        // v0.3.8 — 새 소켓을 여는 순간부터 5초 유예를 다시 세고, 이전 소켓의 통계 전송 표시를 비운다.
        touchFrameClock()
        statsSendInFlight = false
        // v0.3.4 · PC v0.10.3 — `/state.api.modes == 1` 이면 보는 기기가 고른 모드를 싣는다.
        let modeParam = pcState.hasStreamModes ? streamMode.rawValue : nil
        // v0.3.11 — 즉각 모드는 소리 없이 영상만(무음 저지연). PC 가 나중에 `&audio=0` 을 지원하면 오디오 믹싱까지
        // 덜 수 있게 파라미터 확장만 열어 둔다(모르는 PC 는 그냥 무시한다).
        let audioParam: Bool? = (modeParam != nil && streamMode == .instant) ? false : nil
        // v0.3.11 빌드 18 · 클로드 #859 (규격 라) — 백그라운드에 있던 시간(초)을 다음 소켓 오픈에 싣고 0 으로 리셋.
        let awayParam = pendingAwaySeconds
        guard let url = connection.webSocketURL(page: pageId, token: token, mode: modeParam, why: why,
                                                 audio: audioParam, away: awayParam) else {
            fail("주소를 만들지 못했어요.")
            return
        }
        pendingAwaySeconds = 0
        let config = URLSessionConfiguration.default
        // v0.3.8 — WebSocket 이 60초 동안 데이터가 없다는 이유로 스스로 끊기던 일(NSURLErrorTimedOut)을 막는다.
        // 끊긴 소켓은 5초 조각 감시(`checkFrameWatchdog`)와 앱 핑 없이도 다음 조각·상태 응답으로 감지한다.
        config.timeoutIntervalForRequest = 300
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
        // v0.3.7 · PC v0.10.5 (규격 나) — /ws 요청에도 X-DuckCast-Device 머리말을 붙인다.
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 32 * 1024 * 1024
        wsTask = task
        task.resume()
        receiveNext(task)
    }

    /// v0.3.11 — `task` 를 명시적으로 받는다. 예전에는 받기 성공 때마다 `self.wsTask`(지금 소켓)로 다시 받기를 걸어,
    /// 소켓을 갈아탄 뒤 늦게 도착한 옛 소켓의 성공 메시지가 새 소켓 위에 받기를 하나 더 걸었다(두 겹으로 읽힘).
    /// 그 이중 수신이 `start`·`frames` 직후 0초 닫힘 → `restart` 재오픈(#856)의 원인이었다.
    private func receiveNext(_ task: URLSessionWebSocketTask? = nil) {
        guard let task = task ?? wsTask else { return }
        task.receive { [weak self] result in
            guard let self = self else { return }
            // 이미 새 소켓으로 갈아탄 뒤 늦게 도착한 옛 소켓 메시지는 버린다.
            guard self.wsTask === task else { return }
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
                self.receiveNext(task)
            case .failure:
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.wsTask === task else { return }
                    self.handleSocketClosed()
                }
            }
        }
    }

    /// 서버가 보낸 0x03(restart) 처리 — 새 키프레임부터 받도록 새 소켓으로 바로 다시 붙는다.
    /// v0.3.9 — `why` 로 다시 붙는 까닭을 PC 에게 보낸다(진단 로그 `app_reopen`).
    private func reopenSocketAfterRestart(why: String = "restart") {
        guard !intentionalDisconnect, let connection = connection else { return }
        // 그사이 끊김으로 재연결이 예약돼 있으면 새 소켓으로 갈음한다(오래된 예약은 깨우지 않는다).
        reconnectGeneration += 1
        reconnectScheduled = false
        touchFrameClock()
        player.ingest(Data([0x03]))
        openSocket(connection: connection, token: token, why: why)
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
            // v0.3.4 · PC v0.10.3 — `{"typing":true,"field":{"text":"…"}}` 이면 입력바에 그 글을 채운다.
            var fieldText: String? = nil
            if let field = object["field"] as? [String: Any], let text = field["text"] as? String {
                fieldText = text
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if typing {
                    self.typingPrefill = fieldText
                    self.typingPromptTick += 1
                    if self.controlEnabled { self.autoKeyboardShowTick += 1 }
                } else {
                    self.autoKeyboardHideTick += 1
                }
            }
        }
        // v0.3.6 · PC v0.10.4 (#807-3) — PC 에서 복사(Ctrl+C)로 클립보드가 바뀔 때마다 `{"clips": 번호}` 가 온다.
        // 번호가 바뀌면 새로고침 버튼 없이도 클립보드를 다시 받는다. `/state.clips` 도 같은 번호다.
        if let clips = object["clips"] as? NSNumber {
            let value = clips.intValue
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.intentionalDisconnect else { return }
                self.noteClipsTick(value)
            }
        }
        // v0.3.15 빌드 32 · PC v0.10.15 — 이 앱이 일시정지/재개됐다(소켓은 그대로, 그림만 멈춤).
        // `{"paused": true}` · `{"paused": false}` — 로그아웃으로 보지 않고 대기 화면만 띄운다.
        if let paused = object["paused"] as? Bool {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.intentionalDisconnect else { return }
                self.notePCPaused(paused)
            }
        }
        // `null`(모를 때)은 지금 상태를 그대로 둔다.
    }

    // MARK: - v0.3.15 빌드 32 · PC v0.10.15 — 일시정지(`paused`) · 보기만(`view_only`)

    /// 이 앱이 PC 에서 일시정지되면(소켓 `{"paused": true}` · `/state.paused == true`) 연결을 끊지 않고
    /// 대기 화면을 띄운다. 재개(`{"paused": false}` · `/state.paused == false`)되면 그 자리에서 이어 간다.
    /// (일시정지 동안 `/state` 는 200 에 paused:true, 나머지 요청은 423 paused 로 온다.)
    private func notePCPaused(_ paused: Bool) {
        touchFrameClock()
        frameStallCount = 0
        if paused {
            if !pcPaused { pcPaused = true }
            // 누르고 있던 키·단추가 눌린 채 남지 않게 조종 대기 표시만 정리한다(권한·제어 모드 설정은 유지).
            controlPending = false
            controlStatusText = nil
        } else {
            if pcPaused { pcPaused = false }
            // 재개되면 바로 최신 상태(화면·권한·대화)를 다시 받는다.
            pollStateBurst()
        }
        if pcState.paused != paused {
            var merged = pcState
            merged.paused = paused
            if paused { merged.controlAllowed = false }
            pcState = merged
        }
    }

    /// `/state` 가 200 에 `paused: true` 로 왔을 때 — 일시정지 응답은 화면·권한·대화·재생목록 칸이 빠진 작은 상태라
    /// 통째로 덮으면 대화·재생목록이 꺼진 것처럼 된다. 남은 시간·접속 기기 목록만 조용히 갱신하고 나머지는 그대로 둔다.
    private func applyPausedState(_ state: PCState) {
        if !pcPaused { pcPaused = true }
        touchFrameClock()
        frameStallCount = 0
        controlPending = false
        controlStatusText = nil
        var merged = pcState
        merged.paused = true
        merged.controlAllowed = false
        if state.connectedDeviceCount >= 0 || !state.connectedDevices.isEmpty {
            merged.connectedDevices = state.connectedDevices
            merged.connectedDeviceCount = max(state.connectedDeviceCount, state.connectedDevices.count)
        }
        if state.doorLeft > 0 {
            merged.doorLeft = state.doorLeft
            if outsideControlLeft != state.doorLeft {
                outsideControlLeft = state.doorLeft
                outsideControlSyncedAt = Date()
            }
        }
        if state.doorMost > 0 {
            merged.doorMost = state.doorMost
            if outsideControlMost != state.doorMost { outsideControlMost = state.doorMost }
        }
        if state.doorPhase == "open" || !state.doorPhase.isEmpty { merged.doorPhase = state.doorPhase }
        pcState = merged
        hasAppliedPCState = true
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
        // v0.3.8 — 영상 조각을 받은 시각을 적어 둔다(5초 조각 감시용).
        touchFrameClock()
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

    // MARK: - v0.3.8 · 클로드 #837-2 — 연결됐다는데 그림이 안 오는 유령 연결 감지

    /// 영상 조각을 마지막으로 받은 시각을 지금으로 옮긴다(여러 스레드에서 부를 수 있어 잠금으로 지킨다).
    private func touchFrameClock() {
        frameLock.lock()
        lastFrameAt = Date()
        frameLock.unlock()
    }

    private func secondsSinceLastFrame() -> TimeInterval {
        frameLock.lock()
        defer { frameLock.unlock() }
        return Date().timeIntervalSince(lastFrameAt)
    }

    /// `.connected` 인데 5초 넘게 조각이 없으면(무음 멈춤·유령 연결) 소켓을 새로 연다.
    /// 세 번 이어지면 앱 재실행 수준으로 완전히 다시 연결한다.
    private func checkFrameWatchdog() {
        guard !intentionalDisconnect, status.isConnected, connection != nil else { return }
        if secondsSinceLastFrame() < DuckCastSession.frameStallTimeout {
            if frameStallCount != 0 { frameStallCount = 0 }
            return
        }
        // 영상(HLS)·파일 바로 재생 중이거나 PC 가 대기·절전·일시정지·송출 중지 상태면 실시간 조각이 안 오는 게 정상이다.
        if pcPaused || mediaPlayer.isActive || pcState.mode == "media" {
            touchFrameClock()
            frameStallCount = 0
            return
        }
        if pcState.sleeping || pcState.resting || !pcState.streaming {
            touchFrameClock()
            frameStallCount = 0
            return
        }
        frameStallCount += 1
        touchFrameClock()   // 다음 5초 유예 시작
        if frameStallCount >= DuckCastSession.frameStallMaxReopens {
            frameStallCount = 0
            hardReconnect(reason: "PC 그림이 계속 안 와요 — 다시 연결할게요")
        } else {
            showNotice("PC 그림이 5초째 안 와요 — 연결을 새로 맺을게요")
            reopenSocketAfterRestart(why: "frames")
        }
    }

    // MARK: - /state 주기 확인

    private func startPolling() {
        stopPolling()
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.pollState()
            // v0.3.8 — 2초마다 묻는 김에 조각이 5초째 안 오는지도 본다.
            self?.checkFrameWatchdog()
        }
        pollTimer = timer
        // v0.3.4 · PC v0.10.3 (#776) — 5초마다 재생 숫자 `{"t":"st", …}` 를 보낸다.
        let stats = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.sendStatsIfNeeded()
        }
        statsTimer = stats
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        statsTimer?.invalidate()
        statsTimer = nil
    }

    /// v0.3.4 — PC v0.10.3 진단 통계. 제어 모드가 꺼져 있어도 PC 가 받는다.
    private func sendStatsIfNeeded() {
        guard !intentionalDisconnect, status.isConnected, pcState.hasStreamStats, let task = wsTask,
              !statsSendInFlight else { return }
        let s = player.snapshotStats()
        let command: [String: Any] = [
            "t": "st",
            "buffer_ms": s.bufferMS,
            "target_ms": s.targetMS,
            "stalls": s.stalls,
            "flushes": s.flushes,
            "rate_changes": s.rateChanges,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: command),
              let text = String(data: data, encoding: .utf8) else { return }
        // v0.3.8 — 앞 전송이 아직 안 끝났으면 건너뛴다(반쯤 죽은 소켓에 5초마다 쌓이지 않게).
        statsSendInFlight = true
        task.send(.string(text)) { [weak self] _ in
            DispatchQueue.main.async { self?.statsSendInFlight = false }
        }
    }

    /// `/state` 에 함께 보내는 재생 정보(v0.10.0 자동 화질·HLS).
    private func currentStateQuery() -> DuckCastAPI.StateQuery {
        var query = DuckCastAPI.StateQuery()
        query.gen = lastVodGeneration
        query.vp9 = false
        if mediaPlayer.isActive && mediaPlayer.isHLS {
            // v0.3.3 · PC v0.10.2 — ct 는 원본 시간(vod.start + 플레이어 시간)이어야
            // 화질을 바꿔도 보던 자리에서 잇는다.
            query.ct = pcState.vodStart + mediaPlayer.currentTime
            query.ahead = mediaPlayer.playbackAhead
        } else {
            query.ct = 0
            query.ahead = player.aheadSeconds
        }
        return query
    }

    func pollState() {
        guard !intentionalDisconnect, let connection = connection else { return }
        // v0.3.7 — 실패 화면으로 넘어간 뒤에는 더 묻지 않는다.
        if status.isFailed { return }
        // v0.3.8 · 클로드 #837-2 — 앞 요청이 아직 끝나지 않았으면 겹쳐 보내지 않고 건너뛴다.
        // (2초 타이머·pollStateBurst·2초 폴링이 겹쳐 /state 요청이 여러 개 동시에 쌓이던 문제.
        //  12초가 넘게 안 끝난 요청이 하나 남아 있으면 버리고 새로 보낸다.)
        if statePollInFlight {
            if let started = statePollStartedAt, Date().timeIntervalSince(started) < 12 { return }
            statePollInFlight = false
        }
        statePollInFlight = true
        statePollStartedAt = Date()
        let token = self.token
        let query = currentStateQuery()
        let generation = connectionGeneration
        Task { [weak self] in
            do {
                let state = try await DuckCastAPI.fetchState(connection: connection, token: token, query: query)
                DispatchQueue.main.async {
                    guard let self = self, self.connection?.id == connection.id,
                          self.connectionGeneration == generation, !self.intentionalDisconnect else { return }
                    self.statePollInFlight = false
                    self.consecutiveStateTimeouts = 0
                    self.applyState(state)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    let sameSession = self.connection?.id == connection.id
                        && self.connectionGeneration == generation && !self.intentionalDisconnect
                    if sameSession { self.statePollInFlight = false }
                    guard sameSession else { return }
                    // v0.3.8 — 취소(새로고침·재연결로 버린 요청)는 실패로 세지 않는다.
                    if DuckCastSession.isCancelled(error) { return }
                    if connection.isOutside && DuckCastSession.isOutsideClosed(error) {
                        let message = (error as? DuckCastAPIError)?.errorDescription
                        self.handleOutsideClosed(message, connectionID: connection.id)
                        return
                    }
                    // v0.3.7 · PC v0.10.5 (규격 라) — 403 full·kicked·밖 409 를 조용히 버리지 않고
                    // PC 가 준 사유와 함께 실패 화면(다시 시도)으로 넘긴다.
                    // (밖 409 답은 error 와 message 에  같은 안내 글을 둘 다 담고 온다 — 어느 쪽을 읽어도 된다.)
                    if let api = error as? DuckCastAPIError {
                        switch api {
                        case .denied(let reason, _) where reason == "view_only":
                            // v0.3.15 빌드 32 · PC v0.10.15 — 보기만 모드는 로그아웃·실패가 아니다.
                            // `/state` 는 200 에 control.allowed=false 로 오므로 다음 폴링에서 그대로 그린다.
                            return
                        case .denied(let reason, _) where reason == "paused":
                            // 일시정지도 실패가 아니다 — 대기 화면만 띄우고 계속 폴링한다.
                            self.notePCPaused(true)
                            return
                        case .denied:
                            self.fail(DuckCastSession.describe(error))
                            return
                        case .http(let code, _) where code == 409 || code == 403:
                            self.fail(DuckCastSession.describe(error))
                            return
                        default:
                            break
                        }
                    }
                    // v0.3.8 · 클로드 #837-2 — `/state` 가 시간 초과로 3번(약 18초) 연달아 실패하면
                    // 유령 연결로 보고 소켓을 새로 맺는다. 다른 일시 오류는 2초 뒤 다음 폴링에서 다시 본다.
                    if DuckCastSession.isTimeout(error) {
                        self.consecutiveStateTimeouts += 1
                        if self.consecutiveStateTimeouts >= 3 {
                            self.consecutiveStateTimeouts = 0
                            self.touchFrameClock()
                            self.showNotice("PC 상태 응답이 없어요 — 연결을 새로 맺을게요")
                            self.reopenSocketAfterRestart(why: "state")
                        }
                    }
                }
            }
        }
    }

    /// v0.3.8 — 이 오류가 시간 초과인지(URLError.timedOut 또는 예전 꼴의 network 문구).
    static func isTimeout(_ error: Error) -> Bool {
        if let urlError = error as? URLError, urlError.code == .timedOut { return true }
        if let api = error as? DuckCastAPIError, case .network(let message) = api {
            return message.contains("시간이 초과") || message.lowercased().contains("timed out")
        }
        return false
    }

    /// v0.3.8 — 취소된 요청(새로고침·재연결로 버린 것)인지.
    static func isCancelled(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    /// `/state` → 앱 상태로 옮기고, PC 가 제어 허락을 거둬 간 순간이면 앱 토글도 끈다(v0.3.1 · 클로드 #714).
    /// v0.3.11 — `fromMedia`: 링크 재생(media)에서 화면(screen)으로 막 돌아온 상태다.
    /// 이때 PC 가 잠시 `allowed = false` 로 보내도 제어 모드를 끄지 않고(곧 `restoreControlAfterMedia` 가 되살린다).
    private func setPCState(_ state: PCState, fromMedia: Bool = false) {
        let wasAllowed = pcState.controlAllowed
        let previousPrivacyOff = pcState.privacyOff
        let previousMode = pcState.mode
        let hadPCState = hasAppliedPCState
        pcState = state
        // v0.3.13 · PC v0.10.12 — 프라이버시 가림막이 꺼진 까닭(`privacy_info.off`)이 새로 채워지면 짧게 알린다.
        // v0.3.13 빌드 26 · 클로드 #890 — 처음 연결 직후 들어온 `off` 는 지난 일(이미 꺼져 있던 상태)이라 무시한다.
        if hadPCState, !state.privacyOff.isEmpty, state.privacyOff != previousPrivacyOff {
            showNotice(DuckCastSession.privacyOffMessage(state.privacyOff))
        }
        // v0.3.13 빌드 26 · 클로드 #890 — 영상/링크 재생 중 `/state.error` 가 새로 채워지면 짧게 알린다.
        // (같은 문구가 /state 마다 다시 와도 한 번만 — 비었다가 다시 차거나 문구가 바뀌면 또 알린다.)
        let errorText = state.stateError.trimmingCharacters(in: .whitespacesAndNewlines)
        if errorText.isEmpty {
            lastStateErrorNotice = ""
        } else if errorText != lastStateErrorNotice,
                  state.mode == "media" || previousMode == "media" || mediaPlayer.isActive {
            lastStateErrorNotice = errorText
            showNotice(errorText)
        }
        // v0.3.13 빌드 26 · 클로드 #890 — `/state.shutdown` 카운트다운·실패 안내.
        syncShutdownState(from: state)
        // v0.3.3 — 영상(media) 재생 중에는 PC 가 control.allowed=false 를 보내지만
        // 제어 모드 스위치는 끄지 않고 유지한다(영상 중 전체 화면·창 전환에 필요).
        // v0.3.14 빌드 27 · 클로드 #894/#895 확정 규격 — `/state.control.off_reason`·`off_no`·`off_text`.
        //   `off_no` 는 처음 받은 값을 외워 두고 커졌을 때만 토스트한다(옛 사유·재연결 후 오탐 방지).
        //   필드가 없는 옛 PC 는 예전처럼 control.allowed true→false 와 `privacy_info.off` 로 판단한다.
        let revoked = state.controlApp && wasAllowed && !state.controlAllowed
            && state.mode != "media" && !fromMedia && !restoreControlWanted
        if state.controlAllowed {
            controlRevokedByPCKey = false
        }
        var handledByOffNo = false
        if state.controlApp {
            let offNo = state.controlOffNo
            if let known = lastControlOffNo {
                if offNo > known {
                    lastControlOffNo = offNo
                    if !state.controlAllowed {
                        handledByOffNo = true
                        noteControlOffEvent(state)
                    }
                } else if offNo < known {
                    // PC 가 다시 켜져 해제 번호가 처음부터 다시 시작됐다 — 기준만 새로 외운다.
                    lastControlOffNo = offNo
                }
            } else {
                // 연결 뒤 처음 받은 번호 — 외워 두기만 하고 옛 사유로 토스트하지 않는다.
                lastControlOffNo = offNo
            }
            if !state.controlAllowed && !handledByOffNo && state.controlOffReason == "hotkey" {
                // 이미 꺼져 있던 상태(첫 /state·재연결)에서도 단축키 해제 사실만 기억해 둔다.
                noteControlOffState(state)
            }
        }
        if revoked && !handledByOffNo {
            // off_no 가 안 커졌거나 옛 PC(필드 없음) — control.allowed true→false 로 안내한다.
            let key = state.stopKeyLabel
            let hasOff = state.controlOffNo > 0 || !state.controlOffReason.isEmpty
            if hasOff {
                if state.controlOffReason == "hotkey" {
                    controlRevokedByPCKey = true
                    controlRevokedKey = key
                }
                autoDisableControlAfterPCRevoked(message: DuckCastSession.controlOffMessage(state), announce: true)
            } else if state.privacyOff == "key" {
                controlRevokedByPCKey = true
                controlRevokedKey = key
                let offText = state.controlOffText.trimmingCharacters(in: .whitespacesAndNewlines)
                autoDisableControlAfterPCRevoked(
                    message: offText.isEmpty ? "PC 단축키(\(key))로 조종이 해제됐어요. PC에서 다시 허용해 주세요." : offText,
                    announce: true)
            } else {
                autoDisableControlAfterPCRevoked(message: "PC에서 제어를 꺼서 제어 모드를 껐어요", announce: true)
            }
        }
    }

    /// v0.3.14 빌드 27 · PC v0.10.13 — `/state.control.off_no` 가 커진 새 해제 사건.
    private func noteControlOffEvent(_ state: PCState) {
        if state.controlOffReason == "hotkey" {
            controlRevokedByPCKey = true
            controlRevokedKey = state.stopKeyLabel
        } else if !state.controlOffReason.isEmpty {
            controlRevokedByPCKey = false
        }
        autoDisableControlAfterPCRevoked(message: DuckCastSession.controlOffMessage(state), announce: true)
    }

    /// 이미 꺼져 있던 상태에서도 단축키 해제 사실만 기억한다(토스트 없음).
    private func noteControlOffState(_ state: PCState) {
        if state.controlOffReason == "hotkey" {
            controlRevokedByPCKey = true
            controlRevokedKey = state.stopKeyLabel
        }
    }

    /// PC 가 알려 준 해제 사유·안내 글로 토스트 문구를 만든다.
    /// v0.3.14 빌드 28 · 클로드 `#898` — `hotkey` 해제 때도 PC 가 보낸 `off_text` 를 먼저 그대로 쓴다.
    /// 비어 있을 때만 기존 fallback 문구를 쓴다.
    static func controlOffMessage(_ state: PCState) -> String {
        // v0.3.15 빌드 32 · PC v0.10.15 — PC 가 이 기기를 보기만(view_only)으로 내렸을 때는 그 안내를 그대로 쓴다.
        if state.viewOnly { return viewOnlyMessage }
        let text = state.controlOffText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        let key = state.stopKeyLabel
        if state.controlOffReason == "hotkey" {
            return "PC 단축키(\(key)) 등으로 조종이 해제됐어요. PC에서 다시 허용해 주세요."
        }
        switch state.controlOffReason {
        case "pc": return "PC에서 제어를 꺼서 제어 모드를 껐어요"
        case "left": return "제어를 켠 기기가 떠나서 조종이 해제됐어요"
        case "pin": return "PC PIN이 바뀌어 조종이 해제됐어요. QR을 다시 찍어 주세요"
        default: return "PC에서 제어를 꺼서 제어 모드를 껐어요"
        }
    }

    /// PC 가 제어를 끄거나 허락을 거둬(`control.allowed` true→false) 앱의 제어 모드도 자동으로 끈다.
    /// v0.3.14 — 까닭에 따라 다른 안내(`message`)를 띄운다(단축키 해제면 단축키 이름을 알려 준다).
    private func autoDisableControlAfterPCRevoked(message: String, announce: Bool) {
        let wasOn = controlEnabled || controlPending
        controlTask?.cancel()
        controlTask = nil
        controlPending = false
        controlStatusText = nil
        controlEnabled = false
        restoreControlWanted = false
        mediaControlWanted = false
        if wasOn, announce, !message.isEmpty {
            showNotice(message)
        }
    }

    /// v0.3.10 — [새로고침] 뒤 제어 모드 되살리기.
    /// - PC 가 제어를 막아 두었으면(`controlLocked`) 되살리지 않는다(보안상 거부·만료는 그대로 존중).
    /// - PC 가 이미 허락한 상태(`controlAllowed`)면 토글만 다시 켠다.
    /// - 영상 재생 중(`media`)에는 PC 가 `control.allowed = false` 로 보내므로 토글만 유지하고,
    ///   PC 화면으로 돌아올 때 다시 확인한다.
    /// - 앱 제어(`controlApp`) PC 는 로그인 토큰마다 허락하므로, 새로고침으로 토큰이 바뀌었으면
    ///   이미 허락된 기기임을 증명해(`startControlAuthFlow`) 새 토큰으로 다시 켠다.
    private func restoreControlIfNeeded(_ state: PCState) {
        guard restoreControlWanted, !intentionalDisconnect, connection != nil else { return }
        if state.controlLocked {
            restoreControlWanted = false
            mediaControlWanted = false
            if controlEnabled { controlEnabled = false }
            showNotice("PC에서 제어를 꺼 두어 제어 모드를 되살리지 못했어요")
            return
        }
        if state.controlAllowed {
            restoreControlWanted = false
            if !controlEnabled { controlEnabled = true }
            return
        }
        if state.mode == "media" {
            if !controlEnabled { controlEnabled = true }
            return
        }
        if !state.controlApp {
            // 구버전 PC — 앱 안 토글만 켜면 된다.
            restoreControlWanted = false
            if !controlEnabled { controlEnabled = true }
            return
        }
        guard !controlPending, token != nil else { return }
        restoreControlWanted = false
        startControlAuthFlow()
    }

    /// v0.3.11 — 링크 재생(media) → PC 화면(screen) 복귀 때 제어 모드를 유지·복원한다.
    /// - PC 가 명시적으로 잠근 경우(`controlLocked`)에는 되살리지 않는다.
    /// - PC 가 이미 허락했으면(`controlAllowed`) 토글만 다시 켠다.
    /// - 아직 허락이 안 내려왔으면(전환 직후) 같은 기기 증명(`startControlAuthFlow`)으로 다시 켠다.
    ///   (PC 가 실제로 꺼 두었으면 PC 가 거절하고 안내만 뜬다.)
    private func restoreControlAfterMedia(_ state: PCState) {
        guard mediaControlWanted else { return }
        mediaControlWanted = false
        if state.controlLocked {
            if controlEnabled { controlEnabled = false }
            return
        }
        if controlEnabled || controlPending { return }
        if state.controlAllowed {
            controlEnabled = true
            return
        }
        if !state.controlApp {
            // 구버전 PC — 앱 안 토글만 켜면 된다.
            controlEnabled = true
            return
        }
        guard !controlPending, token != nil else { return }
        startControlAuthFlow()
    }

    private func applyState(_ state: PCState, allowSocketReopen: Bool = true) {
        // v0.3.15 빌드 32 · PC v0.10.15 — 일시정지(paused: true)는 로그아웃·연결 끊김이 아니다.
        // 일시정지 중 `/state` 는 200 에 paused:true 로 오고 화면·권한·대화·재생목록 칸이 빠져 있다 —
        // 통째로 덮지 않고 대기 화면만 띄우며 계속 폴링·수신한다(재개되면 다음 `/state` 로 바로 이어 간다).
        if state.paused {
            applyPausedState(state)
            return
        }
        // 소켓의 `{"paused": false}` 를 놓쳤어도 `/state` 가 정상으로 오면 일시정지를 풀어 준다.
        if pcPaused { notePCPaused(false) }
        // v0.3.11 · 클로드 #854 — PC 앱이 다시 켜지면 generation 이 0 부터 다시 시작한다.
        // 켜 두면 `screenSwitchGeneration` 가드가 새 영상(낮은 generation)을 계속 막으므로 여기서 푼다.
        if lastStateGeneration >= 0 && state.generation < lastStateGeneration {
            screenSwitchGeneration = nil
        }
        lastStateGeneration = state.generation
        // v0.3.10 · PC v0.10.8 (클로드 #851 규격 가) — `d=screen` 전환 전에 보낸 `/state` 가 늦게 도착해
        // 아직 `media` 로 보이면, 이전 영상으로 되돌아가지 않도록 무시한다(새 영상은 generation 이 더 크다).
        // v0.3.11 · 클로드 #854 — vod 가 없는 영상(생방송 링크)은 `vod.generation` 이 -1 이라 `/state` 맨 바깥의
        // `generation` 으로 비교한다(예전에는 -1 이라 새 영상까지 계속 버렸다).
        if let cutoff = screenSwitchGeneration {
            if state.mode == "media" {
                let generation = state.vodGeneration >= 0 ? state.vodGeneration : state.generation
                if generation < 0 || generation <= cutoff { return }
                screenSwitchGeneration = nil
            }
        }
        let previousMode = pcState.mode
        let enteringMedia = previousMode != "media" && state.mode == "media"
        let leavingMedia = previousMode == "media" && state.mode != "media"
        // v0.3.12 — 화질 전환 등으로 새 조각 주소가 오면 보던 절대 시각으로 옮겨 간다(싱크 유지).
        // 같은 영상(`playId` 가 같음)의 주소가 바뀐 화질 전환·재연결에만 쓴다(다른 영상이면 0초부터).
        let previousVideoTime = (mediaPlayer.isActive && mediaPlayer.isHLS) ? mediaPlayer.displayTime : nil
        let previousPlayId = pcState.playId
        // v0.3.11 — 링크 재생(media) 동안 켜져 있던 제어 모드를 기억했다가 PC 화면(screen)으로 돌아오면 되살린다.
        if enteringMedia {
            mediaControlWanted = controlEnabled || controlPending
        } else if state.mode == "media", controlEnabled || controlPending {
            mediaControlWanted = true
        }
        setPCState(state, fromMedia: leavingMedia)
        // v0.3.13 빌드 26 · 클로드 #890 — 이제 이번 연결의 `/state` 를 한 번 반영했다(다음부터 변화만 안내).
        hasAppliedPCState = true
        // v0.3.10 — 새로고침으로 토큰이 바뀌었어도 켜 두었던 제어 모드를 되살린다(PC 가 막았으면 안 되살림).
        restoreControlIfNeeded(state)
        // v0.3.11 — media → screen 복귀: 제어 모드가 꺼졌으면 PC 가 잠그지 않은 한 되살린다.
        if leavingMedia { restoreControlAfterMedia(state) }
        // v0.3.3 — PC 영상(media)을 AVPlayer 로 보는 동안 실시간 스트림 소리는 음소거(PC 소리 겹침 방지).
        player.setMediaMuted(state.mode == "media")
        // v0.3.6 (#807-1) — 즉각 모드 목표 버퍼는 PC 송출 fps(그림 간격)로 정한다.
        if state.fps > 0 { player.setSourceFPS(state.fps) }
        // v0.3.9 · 클로드 #842 — 밖(터널) 연결이면 즉각 모드 목표·여유를 넉넉히(집 안 LAN 은 저지연 그대로).
        player.setOutside(connection?.isOutside == true)

        // v0.3.4 · PC v0.10.3 — 밖 주소: 남은 시간을 키체인에 적어 두고, 다 되면 바로 지우고 안내한다.
        if state.outsideMost > 0 || state.outsideLeft > 0 {
            if connection?.isOutside == true {
                if state.outsideLeft <= 0 {
                    handleOutsideClosed("밖 주소 시간이 다 됐어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
                    return
                }
                OutsideSessionStore.touch(left: state.outsideLeft, most: state.outsideMost)
            }
        }
        // v0.3.6 · PC v0.10.4 (#807-7, #809) — 앱 안 '외부 연결(임시 주소)' 상태(`/state.door`: phase·left·most·can).
        if state.hasOutsideAPI {
            syncOutsideControl(from: state)
        }
        // v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — 한 줄 대화(`/state.chat` · `/api/chat`) 1초 폴링.
        syncChat(from: state)
        // v0.3.6 · PC v0.10.4 (#807-3) — `/state.clips` 번호가 바뀌면 클립보드를 다시 받는다.
        noteClipsTick(state.clipsTick)
        // v0.3.6 — 클립보드는 화면 모드에서도 한 번 받아 둔다(링크 입력칸 placeholder 가 클립보드 1번 URL 을 보여 준다).
        if state.hasClipboardAPI && !clipLoaded && !clipLoading && Date().timeIntervalSince(lastClipboardAttemptAt) > 5 {
            refreshClipboard(silent: true)
        }

        // ── 지금 재생 중인 영상 URL 추적(PC v0.10.3 `/state.source` → 앱이 시작했거나 클립보드·기억한 제목) ──
        if state.mode == "media" {
            if let pending = pendingPlayURL, state.playId > pendingBasePlayId {
                // 앱이 시작한 영상이 실제로 열렸다 — 그 주소로 확정하고 기다리던 값을 지운다.
                urlPlayId = state.playId
                currentPlayURL = pending
                pendingPlayURL = nil
                pendingBasePlayId = -1
            } else if state.playId != urlPlayId {
                urlPlayId = state.playId
                if pendingPlayURL == nil {
                    currentPlayURL = matchClipURL(for: state.title)
                }
            } else if let pending = pendingPlayURL, currentPlayURL.isEmpty {
                currentPlayURL = pending
            } else if currentPlayURL.isEmpty, !state.title.isEmpty {
                currentPlayURL = matchClipURL(for: state.title)
            }
            // v0.3.4 (#2) — PC 가 지금 트는 링크 주소를 직접 내려 준다(`source.url`). 파일이면 url 이 빈칸.
            if !state.sourceURL.isEmpty {
                if currentPlayURL != state.sourceURL { currentPlayURL = state.sourceURL }
                if !state.title.isEmpty { rememberURL(state.sourceURL, title: state.title) }
                pendingPlayURL = nil
                pendingBasePlayId = -1
            }
            if pendingPlayURL == nil, !currentPlayURL.isEmpty, !state.title.isEmpty {
                rememberURL(currentPlayURL, title: state.title)
                // v0.3.14 — `최근 재생` 항목 제목을 PC 가 알려 준 제목으로 채운다.
                updateRecentPlayedTitle(url: currentPlayURL, title: state.title)
            }
        } else {
            urlPlayId = -1
            if !currentPlayURL.isEmpty { currentPlayURL = "" }
            if previousMode == "media" {
                // v0.3.3 — VOD(AVPlayer) → 실시간 PC 화면: 오디오 세션을 다시 켜고
                // 스트림 소켓을 새로 붙여 소리가 먹통이던 문제를 고친다.
                // v0.3.10 — 링크 재생 동안 멈춰 있던 PC 화면 파이프라인을 깨끗이 비우고 새 소켓의 초기화 조각부터 받는다.
                // (AVPlayer·AirPlay 경로가 남아 PC 화면으로 돌아오지 못하던 문제)
                configureAudioSession()
                player.reset()
                // v0.3.11 — startConnection 안에서 부를 때는 바로 뒤에 openSocket 이 이어지므로 두 번 열지 않는다.
                if allowSocketReopen {
                    reopenSocketAfterRestart(why: "media")
                }
            }
        }
        if state.vodGeneration >= 0 {
            lastVodGeneration = state.vodGeneration
        } else if state.mode != "media" {
            lastVodGeneration = -1
        }
        // PC 가 영상 링크를 조각(HLS)으로 내보내면 AVPlayer 로 바로 재생한다.
        // v0.3.10 · PC v0.10.8 (클로드 #851 규격 나) — `vod.mending == true` 면 PC 가 끊긴 영상을 다시 잇는 중이다.
        //   고정 멈춤 오류로 보고 끄지 않고, 새 hls 주소가 올 때까지 기다렸다가 자연스럽게 이어서 연다.
        let mending = state.mode == "media" && state.vodMending
        mediaPlayer.setMending(mending)
        if mending && !lastVodMending { showNotice("PC가 끊긴 영상을 다시 잇는 중이에요") }
        lastVodMending = mending
        if state.mode == "media", !state.vodHLS.isEmpty, let url = URL(string: state.vodHLS) {
            if state.vodHLS != hlsSuppressedURL {
                let isNewURL = state.vodHLS != lastOpenedHLSURL
                if isNewURL { lastOpenedHLSURL = state.vodHLS }
                // v0.3.12 — 새 주소(화질 전환·재연결)면 보던 자리로 tolerance 0 시크한 뒤 새 AVPlayer 시계로 재생한다.
                var resumeLocal: Double? = nil
                if isNewURL, state.playId == previousPlayId, let oldTime = previousVideoTime {
                    var local = oldTime - state.vodStart
                    if local < 0.05 { local = 0 }
                    if state.vodMedia > 0, local > state.vodMedia { local = state.vodMedia }
                    resumeLocal = local
                }
                mediaPlayer.playHLS(url: url, title: state.title, resumeLocal: resumeLocal)
                mediaPlayer.updateVodMeta(start: state.vodStart, media: state.vodMedia, total: state.duration)
                if isNewURL, let target = pendingSeekTarget {
                    pendingSeekTarget = nil
                    let local = target - state.vodStart
                    if local > 0.05 {
                        mediaPlayer.seekWhenReady(to: local)
                    }
                }
            } else {
                mediaPlayer.updateVodMeta(start: state.vodStart, media: state.vodMedia, total: state.duration)
            }
        } else if mending {
            // 다시 잇는 중에는 아직 hls 주소가 비어 있을 수 있다 — 플레이어를 끄지 않고 기다린다.
        } else {
            if state.mode != "media" {
                hlsSuppressedURL = nil
                lastOpenedHLSURL = nil
                pendingSeekTarget = nil
            }
            mediaPlayer.stopHLS()
        }
    }

    // MARK: - 잠금모드 · 화질 · 시크 · 클립보드 (v0.3.3 · PC v0.10.2)

    /// 잠금모드 켜기 — 화면 터치·PC 조종·사이드바 조작을 모두 막는다.
    /// 풀기는 화면 구석의 자물쇠를 옆으로 밀어야 한다(PlayerScreen 이 그 자물쇠를 그린다).
    func lockScreen() {
        if uiLocked { return }
        uiLocked = true
    }

    func unlockScreen() {
        guard uiLocked else { return }
        uiLocked = false
        showNotice("잠금을 풀었어요")
    }

    /// `POST /quality` (`q=auto` 또는 `q=높이`). 응답의 `quality_state` 로 화질 칸을 바로 바꾼다.
    func setQuality(_ value: String) {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        let q = value.isEmpty ? "auto" : value
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/quality",
                                                      form: ["q": q], token: token)
                DispatchQueue.main.async {
                    guard let self = self, self.connection == connection else { return }
                    if json["ok"] as? Bool ?? false {
                        var state = self.pcState
                        PCState.applyQuality(json, to: &state)
                        self.pcState = state
                        if let notice = json["notice"] as? String, !notice.isEmpty {
                            self.showNotice(notice)
                        }
                        self.pollStateBurst()
                    } else {
                        self.showNotice(json["error"] as? String ?? "화질을 바꾸지 못했어요.")
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    /// 플레이어에서 고른 원본 시간(초)으로 옮긴다. `vod.start` 이전·아직 안 만든 구간이면 PC 에 `/vod-seek`.
    func seekVodAbsolute(_ target: Double) {
        guard !uiLocked else { return }
        let t = max(0, target)
        let start = pcState.vodStart
        let span = pcState.vodMedia
        let needPc: Bool
        if t < start - 0.05 {
            needPc = true
        } else if span > 0 {
            needPc = t > start + span - 0.15
        } else {
            needPc = t > start + 0.5
        }
        if !needPc {
            mediaPlayer.seekLocal(to: max(0, t - start))
            return
        }
        seekVod(to: t)
    }

    /// `POST /vod-seek t=초` — PC 가 그 지점부터 새 조각을 만든다.
    func seekVod(to seconds: Double) {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        let target = max(0, seconds)
        mediaPlayer.isLoading = true
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/vod-seek",
                                                      form: ["t": String(format: "%.1f", target)], token: token)
                DispatchQueue.main.async {
                    guard let self = self, self.connection == connection else { return }
                    if json["ok"] as? Bool ?? false {
                        if json["native"] as? Bool ?? false {
                            // 이미 만든 조각 안 — 플레이어가 그 자리로 바로 옮긴다.
                            self.mediaPlayer.seekLocal(to: max(0, target - self.pcState.vodStart))
                            self.mediaPlayer.isLoading = false
                        } else {
                            self.pendingSeekTarget = target
                        }
                        self.pollState()
                        self.pollStateBurst()
                    } else {
                        self.mediaPlayer.isLoading = false
                        self.showNotice(json["error"] as? String ?? "그 위치로 옮기지 못했어요.")
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.mediaPlayer.isLoading = false
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    /// `GET /api/clipboard` — PC 에서 복사한 링크 최근 5개.
    func refreshClipboard(silent: Bool = false) {
        guard !intentionalDisconnect, pcState.hasClipboardAPI, let connection = connection else { return }
        // v0.3.15 빌드 32 · PC v0.10.15 — 일시정지(423 paused) · 보기만(403 view_only) 동안에는 클립보드를 받지 않는다.
        if pcPaused {
            clipLoading = false
            return
        }
        if pcState.viewOnly {
            clipLoading = false
            clipLoaded = true
            clipOn = false
            clipError = nil
            return
        }
        if clipLoading {
            // 받는 중에 클립보드가 또 바뀌었으면(자동 동기화) 끝난 뒤 한 번 더 받는다.
            clipNeedsRefresh = true
            return
        }
        let token = self.token
        clipLoading = true
        lastClipboardAttemptAt = Date()
        if !silent { clipError = nil }
        Task { [weak self] in
            do {
                let snapshot = try await DuckCastAPI.clipboard(connection: connection, token: token)
                DispatchQueue.main.async {
                    guard let self = self, self.connection == connection else { return }
                    self.clipLoading = false
                    self.clipOn = snapshot.on
                    self.clipItems = snapshot.items
                    // v0.3.12 · 규격 다 — 글·이미지 목록도 반영(없으면 빈 배열).
                    self.clipTexts = snapshot.texts
                    self.clipImages = snapshot.images
                    let textIds = Set(snapshot.texts.map { $0.id })
                    if self.clipTextData.keys.contains(where: { !textIds.contains($0) }) {
                        self.clipTextData = self.clipTextData.filter { textIds.contains($0.key) }
                    }
                    let imageIds = Set(snapshot.images.map { $0.id })
                    if self.clipImageThumbs.keys.contains(where: { !imageIds.contains($0) }) {
                        self.clipImageThumbs = self.clipImageThumbs.filter { imageIds.contains($0.key) }
                    }
                    self.clipLoaded = true
                    self.clipError = nil
                    if self.pcState.mode == "media", self.currentPlayURL.isEmpty {
                        self.currentPlayURL = self.matchClipURL(for: self.pcState.title)
                    }
                    if self.clipNeedsRefresh {
                        self.clipNeedsRefresh = false
                        self.refreshClipboard(silent: true)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self, self.connection == connection else { return }
                    self.clipLoading = false
                    self.clipNeedsRefresh = false
                    if !silent { self.clipError = DuckCastSession.describe(error) }
                }
            }
        }
    }

    /// v0.3.6 · PC v0.10.4 (#807-3) — PC 클립보드 번호(`{"clips": 번호}`·`/state.clips`)가 바뀌면
    /// 새로고침 버튼 없이도 `GET /api/clipboard` 로 다시 받는다.
    private func noteClipsTick(_ value: Int) {
        guard value != lastClipsTick else { return }
        let firstSeen = lastClipsTick < 0
        lastClipsTick = value
        if !firstSeen, pcState.hasClipboardAPI {
            refreshClipboard(silent: true)
        }
    }

    // MARK: - v0.3.12 · PC v0.10.10 (클로드 #867 규격 다) — 클립보드 글·이미지

    /// 글 하나의 전체 글을 돌려준다(이미 받아 뒀으면 그것, 미리보기로 충분하면 미리보기).
    @MainActor
    func clipFullText(for item: PCClipTextItem) async -> String? {
        if let cached = clipTextData[item.id] { return cached }
        if !item.needsFetch { return item.preview }
        guard let connection = connection else { return nil }
        let token = self.token
        do {
            let text = try await DuckCastAPI.clipText(connection: connection, token: token, id: item.id)
            if self.connection?.id == connection.id { clipTextData[item.id] = text }
            return text
        } catch {
            showNotice(DuckCastSession.describe(error))
            return nil
        }
    }

    /// `doc.on.doc` 복사 버튼 — 글을 받아(필요하면) 클립보드에 넣는다.
    /// v0.3.12 빌드 21 · 클로드 #871 — `secret == true` 인 비밀 글은 이 기기 안에서만(같은 Apple 계정의 다른 기기·
    /// Universal Clipboard 로 퍼지지 않게 `localOnly`) 복사하고 2분 뒤 저절로 사라지게 한다.
    @MainActor
    func copyClipText(_ item: PCClipTextItem) async -> Bool {
        guard let text = await clipFullText(for: item) else { return false }
        if item.secret {
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: text]],
                                          options: [.localOnly: true,
                                                    .expirationDate: Date().addingTimeInterval(120)])
        } else {
            UIPasteboard.general.string = text
        }
        return true
    }

    /// 이미지 썸네일(`w=320`)을 받아 둔다(클립보드 카드를 펼치거나 목록이 바뀔 때 부른다).
    @MainActor
    func loadClipThumbnail(_ image: PCClipImage) {
        guard clipImageThumbs[image.id] == nil, !clipImageLoading.contains(image.id),
              let connection = connection else { return }
        clipImageLoading.insert(image.id)
        let token = self.token
        Task { [weak self] in
            guard let self = self else { return }
            let data = try? await DuckCastAPI.clipImage(connection: connection, token: token, id: image.id, width: 320)
            self.clipImageLoading.remove(image.id)
            if let data = data, self.connection?.id == connection.id {
                self.clipImageThumbs[image.id] = data
            }
        }
    }

    /// 이미지 복사 아이콘 — 원본(`w` 없이)을 받아 `UIPasteboard.general.image` 에 넣는다.
    @MainActor
    func copyClipImage(_ image: PCClipImage) async -> Bool {
        guard let connection = connection else { return false }
        let token = self.token
        do {
            let data = try await DuckCastAPI.clipImage(connection: connection, token: token, id: image.id, width: nil)
            guard let picture = UIImage(data: data) else {
                showNotice("이미지를 읽지 못했어요.")
                return false
            }
            UIPasteboard.general.image = picture
            return true
        } catch {
            showNotice(DuckCastSession.describe(error))
            return false
        }
    }

    // MARK: - v0.3.6 · PC v0.10.4 (#807-5, #807-7) — 절전모드 · 앱 안 '밖에서 쓰기'

    /// `POST /power d=sleep|wake` — PC 화면을 검게 덮고 보내기를 쉬는 절전모드.
    /// `/state.api.power != 1` 인 구버전 PC 는 호출하지 않는다(`togglePowerSleeping` 이 `goResting()` 으로 폴백).
    func setPowerSleeping(_ sleep: Bool) {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        let d = sleep ? "sleep" : "wake"
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/power",
                                                      form: ["d": d], token: token)
                DispatchQueue.main.async {
                    guard let self = self, self.connection?.id == connection.id else { return }
                    let ok = (json["ok"] as? Bool) ?? (json["error"] == nil)
                    if ok {
                        var state = self.pcState
                        if let sleeping = json["sleeping"] as? Bool {
                            state.sleeping = sleeping
                        } else if let screen = json["screen"] as? [String: Any], let sleeping = screen["sleeping"] as? Bool {
                            state.sleeping = sleeping
                        } else {
                            state.sleeping = sleep
                        }
                        self.pcState = state
                        self.showNotice(sleep ? "절전모드 — PC 화면을 꺼 두었어요" : "절전 해제 — PC 화면이 돌아왔어요")
                        self.pollState()
                        self.pollStateBurst()
                    } else {
                        self.showNotice(json["error"] as? String ?? "절전모드를 바꾸지 못했어요.")
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    /// 화면 전환 카드·상단 메뉴의 [🌙 절전모드] 버튼.
    /// 새 PC(`/state.api.power == 1`)는 `/power`, 구버전 PC 는 예전 대기모드(`goResting()`)로 폴백한다.
    func togglePowerSleeping() {
        if pcState.hasPowerAPI {
            setPowerSleeping(!pcState.sleeping)
        } else {
            goResting()
        }
    }

    // MARK: - v0.3.12 · PC v0.10.10 (클로드 #867 규격 라) — 모니터 밝기/어둡게

    /// `POST /bright` — `d=dim`(가장 어둡게) · `d=back`(원래대로) · `d=set&level=30`(해당 밝기).
    func postBright(d: String, level: Int? = nil) {
        guard !uiLocked, pcState.hasBrightAPI, let connection = connection else { return }
        let token = self.token
        var form = ["d": d]
        if let level = level { form["level"] = String(max(0, min(100, level))) }
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/bright", form: form, token: token)
                DispatchQueue.main.async {
                    guard let self = self, self.connection?.id == connection.id else { return }
                    let ok = (json["ok"] as? Bool) ?? (json["error"] == nil)
                    if ok {
                        var state = self.pcState
                        if let bright = json["bright"] as? [String: Any] {
                            PCState.applyBright(bright, to: &state)
                        } else if let screen = json["screen"] as? [String: Any],
                                  let bright = screen["bright"] as? [String: Any] {
                            PCState.applyBright(bright, to: &state)
                        }
                        self.pcState = state
                        if let text = json["text"] as? String, !text.isEmpty { self.showNotice(text) }
                        self.pollState()
                        self.pollStateBurst()
                    } else {
                        self.showNotice(json["error"] as? String ?? "모니터 밝기를 바꾸지 못했어요.")
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.showNotice(DuckCastSession.describe(error)) }
            }
        }
    }

    /// 모니터 밝게/어둡게 토글.
    /// - PC v0.10.10 밝기 API(`/state.api.bright == 1`)가 있고 `can != false` 면 `POST /bright`(dim/back).
    /// - 없으면(구버전 PC) 기존 `resting`(절전/어두운 모드) 토글로 연결한다.
    func toggleMonitorBright() {
        guard !uiLocked, connection != nil else { return }
        if pcState.hasBrightAPI, pcState.brightCan != false {
            postBright(d: pcState.brightOn ? "back" : "dim")
            return
        }
        if pcState.sleeping {
            setPowerSleeping(false)
            return
        }
        if pcState.resting {
            chooseWindow("full")
            showNotice("PC 모니터를 다시 밝혔어요")
        } else {
            goResting()
        }
    }

    /// 밝기 슬라이더·단계 버튼 — `POST /bright d=set&level=`.
    func setMonitorBrightness(_ level: Int) {
        guard pcState.hasBrightAPI, pcState.brightCan != false else { return }
        postBright(d: "set", level: level)
    }

    // MARK: - v0.3.13 · PC v0.10.12 — 원탭 `현재 주소`(GET /current_url) · `프라이버시`(POST /privacy)

    /// `재생목록` 카드의 [현재 주소] — PC 브라우저가 보고 있는 지금 주소를 읽어 URL 칸에 채운다.
    /// v0.3.13 · PC v0.10.12 (셋톡 #883 확정 규격 가):
    /// - `/state.api.current_url == 1` 일 때만 `GET /api/current_url` 을 부른다(아니면 업데이트 안내 토스트).
    /// - HTTP 200 이어도 `ok == false` 면 PC 가 준 `error` 를 그대로 토스트로 띄운다.
    /// - `secret == true` 면 로그인 열쇠가 든 주소일 수 있어 원문 대신 `host/…` 로 가려서 칸에 채운다.
    func fetchCurrentURL() {
        guard !uiLocked, let connection = connection else { return }
        guard pcState.hasCurrentURLAPI else {
            showNotice("PC 덕캐스트를 v0.10.12로 업데이트하면 쓸 수 있어요")
            return
        }
        guard !currentURLBusy else { return }
        currentURLBusy = true
        let token = self.token
        Task { [weak self] in
            do {
                let result = try await DuckCastAPI.currentURL(connection: connection, token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.currentURLBusy = false
                    guard self.connection?.id == connection.id else { return }
                    if result.secret {
                        let host = URL(string: result.url)?.host ?? ""
                        let masked = host.isEmpty ? "비밀 주소 …" : "\(host)/…"
                        // v0.3.13 빌드 26 · 클로드 #890 — 입력 칸에는 가려서 보여 주고, 원본 주소는 메모리에 둔다.
                        // `[▶ 바로 재생]` 은 이 원본 주소로 요청한다(칸을 직접 고치면 기억한 원본을 버린다).
                        self.secretCurrentURL = result.url
                        self.secretCurrentDisplay = masked
                        self.linkDraft = masked
                        self.showNotice("비밀 주소라 원문 대신 가려서 채웠어요 — [바로 재생]은 원래 주소로 돼요")
                    } else {
                        self.secretCurrentURL = nil
                        self.secretCurrentDisplay = ""
                        self.linkDraft = result.url
                        let browser = result.browser.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.showNotice(browser.isEmpty ? "현재 주소를 링크 칸에 채웠어요" : "현재 주소를 링크 칸에 채웠어요 (\(browser))")
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.currentURLBusy = false
                    guard self.connection?.id == connection.id else { return }
                    let text = DuckCastSession.describe(error)
                    if !text.isEmpty { self.showNotice(text) }
                }
            }
        }
    }

    /// `프라이버시` 토글 — PC 모니터를 검은 가림막으로 덮는다(아이패드에는 PC 화면이 그대로 보임).
    /// v0.3.13 · PC v0.10.12 (셋톡 #883 확정 규격 나):
    /// - `POST /privacy` `on=1`/`on=0` (토글 없음 — 지금 상태의 반대값을 명시해서 보낸다).
    /// - `/state.screen.privacy_info.can == false` 면 `reason` 안내 · 밖에서 쓰기 중에는 켜기 불가(끄기만).
    func togglePrivacy() {
        guard !uiLocked, connection != nil else { return }
        if connection?.isOutside == true && !pcState.privacy {
            showNotice("외부 연결 중에는 프라이버시 가림막을 켤 수 없어요 (끄기만 돼요)")
            return
        }
        if !pcState.privacy, pcState.privacyCan == false {
            // v0.3.13 빌드 26 · 클로드 #890 — raw reason(old_windows·no_key …) 대신
            // PC 가 준 사람용 글(`privacy_info.error`)을 먼저 보여 준다.
            let errorText = pcState.privacyError.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = pcState.privacyReason.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = !errorText.isEmpty ? errorText : reason
            showNotice(message.isEmpty ? "지금은 프라이버시 가림막을 켤 수 없어요" : message)
            return
        }
        setPrivacy(!pcState.privacy)
    }

    func setPrivacy(_ on: Bool) {
        guard !uiLocked, let connection = connection else { return }
        guard pcState.hasPrivacyAPI else {
            showNotice("PC 덕캐스트를 v0.10.12로 업데이트하면 쓸 수 있어요")
            return
        }
        guard !privacyBusy else { return }
        privacyBusy = true
        let token = self.token
        Task { [weak self] in
            do {
                // 확정 규격 나 — `POST /privacy` `on=1`|`on=0` (명시 전송 · 최대 3초 걸릴 수 있어 로딩 표시).
                let json = try await DuckCastAPI.privacy(connection: connection, token: token, on: on)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.privacyBusy = false
                    guard self.connection?.id == connection.id else { return }
                    let ok = (json["ok"] as? Bool) ?? (json["error"] == nil && json["reason"] == nil)
                    if ok {
                        var state = self.pcState
                        var applied = false
                        if let screen = json["screen"] as? [String: Any] {
                            PCState.applyScreen(screen, to: &state)
                            if screen["privacy"] != nil { applied = true }
                        }
                        if json["privacy"] != nil {
                            PCState.applyPrivacy(json["privacy"], to: &state)
                            applied = true
                        }
                        if json["on"] != nil {
                            PCState.applyPrivacy(json["on"], to: &state)
                            applied = true
                        }
                        if !applied { state.privacy = on }
                        self.pcState = state
                        self.showNotice(state.privacy ? "프라이버시 가림막을 켰어요" : "프라이버시 가림막을 껐어요")
                        self.pollState()
                        self.pollStateBurst()
                    } else {
                        let message = (json["error"] as? String) ?? ""
                        self.showNotice(message.isEmpty ? "프라이버시 가림막을 바꾸지 못했어요." : message)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.privacyBusy = false
                    guard self.connection?.id == connection.id else { return }
                    let text = DuckCastSession.describe(error)
                    if !text.isEmpty { self.showNotice(text) }
                }
            }
        }
    }

    // MARK: - v0.3.13 빌드 25 · PC v0.10.12 — 중지 후 시스템 종료(POST /api/shutdown)

    /// `≡` 메뉴의 [중지 후 시스템 종료] — 송출을 중지하고 PC를 종료한다.
    /// - `/state.api.shutdown == 1` 인 PC(v0.10.12+)에서만 동작한다(아니면 "PC 업데이트 후 사용 가능" 안내).
    /// - `POST /api/shutdown` `confirm=1` (PIN 쿠키·앱 머리말 포함) → `{"ok":true,"left":10}`.
    ///   v0.3.13 빌드 26 · 클로드 #890: 성공해도 **연결을 끊지 않는다** — 카운트다운 배너(`[취소]`)로
    ///   취소할 수 있고 윈도우가 거절한 까닭(`/state.shutdown.error`)도 볼 수 있어야 하기 때문이다.
    ///   PC 가 실제로 꺼져 연결이 끊긴 뒤에만 `finishShutdownToHome()` 이 홈으로 돌려보낸다.
    /// - 확인 팝업(`송출을 중지하고 PC를 종료할까요?`)은 PlayerScreen 이 띄우고, 이 메서드는 실제 요청만 한다.
    func shutdownPC() {
        guard let connection = connection else { return }
        guard pcState.hasShutdownAPI else {
            showNotice("PC 업데이트 후 사용 가능")
            return
        }
        guard !shutdownBusy else { return }
        shutdownBusy = true
        let token = self.token
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.shutdown(connection: connection, token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.shutdownBusy = false
                    guard self.connection?.id == connection.id else { return }
                    let ok = (json["ok"] as? Bool) ?? (json["error"] == nil)
                    if ok {
                        let left = DuckCastSession.intValue(json["left"]) ?? 0
                        self.shutdownRequested = true
                        self.shutdownGraceUntil = Date().addingTimeInterval(2.5)
                        self.applyShutdownLeft(left)
                        if left <= 0 { self.showNotice("이미 PC를 끄는 중이에요") }
                        self.pollState()
                        self.pollStateBurst()
                    } else {
                        let reason = (json["reason"] as? String) ?? ""
                        let text = ((json["error"] as? String) ?? (json["message"] as? String) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        self.showNotice(text.isEmpty ? DuckCastSession.shutdownReasonMessage(reason) : text)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.shutdownBusy = false
                    guard self.connection?.id == connection.id else { return }
                    let text = DuckCastSession.describe(error)
                    self.showNotice(text.isEmpty ? "PC를 종료하지 못했어요." : text)
                }
            }
        }
    }

    /// v0.3.13 빌드 26 · 클로드 #890 — PC 끄기 카운트다운 배너의 [취소] → `POST /api/shutdown cancel=1`.
    /// - 성공: 카운트다운·요청 표시를 내리고 "PC 끄기를 취소했어요".
    /// - 이미 끄는 중(`reason: "late"`): "이미 끄는 중이라 취소하지 못했어요" 토스트(연결은 유지, 끊기면 홈으로).
    /// - 그 밖의 reason 은 PC `error` / `shutdownReasonMessage(reason)` 로 안내.
    func cancelShutdown() {
        guard let connection = connection else { return }
        guard pcState.hasShutdownAPI else {
            showNotice("PC 업데이트 후 사용 가능")
            return
        }
        guard !shutdownBusy else { return }
        shutdownBusy = true
        let token = self.token
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.shutdown(connection: connection, token: token, cancel: true)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.shutdownBusy = false
                    guard self.connection?.id == connection.id else { return }
                    let ok = (json["ok"] as? Bool) ?? (json["error"] == nil)
                    if ok {
                        self.shutdownRequested = false
                        self.shutdownGraceUntil = Date().addingTimeInterval(2.0)
                        self.applyShutdownLeft(0)
                        self.showNotice("PC 끄기를 취소했어요")
                    } else {
                        let reason = (json["reason"] as? String) ?? ""
                        let text = ((json["error"] as? String) ?? (json["message"] as? String) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if reason == "late" {
                            // 이미 윈도우에 종료를 넘긴 뒤 — 취소할 수 없다. 배너만 내리고 끊기면 홈으로 간다.
                            self.shutdownGraceUntil = Date().addingTimeInterval(2.0)
                            self.applyShutdownLeft(0)
                            self.showNotice("이미 끄는 중이라 취소하지 못했어요")
                        } else {
                            self.showNotice(text.isEmpty ? DuckCastSession.shutdownReasonMessage(reason) : text)
                        }
                    }
                    self.pollState()
                    self.pollStateBurst()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.shutdownBusy = false
                    guard self.connection?.id == connection.id else { return }
                    let text = DuckCastSession.describe(error)
                    self.showNotice(text.isEmpty ? "PC 끄기를 취소하지 못했어요." : text)
                }
            }
        }
    }

    /// v0.3.13 빌드 26 · 클로드 #890 — `POST /api/shutdown` 실패 reason 코드 → 사람이 읽을 문구.
    /// (PC 가 `error` 를 함께 주면 그 글을 먼저 쓴다.)
    static func shutdownReasonMessage(_ code: String) -> String {
        switch code {
        case "bad_request": return "확인을 누른 것이 아니라서 끄지 않았어요."
        case "locked": return "PC에서 앱 조종을 막아 두었어요. PC 앱에서 조종을 다시 허용하면 쓸 수 있어요."
        case "failed": return "윈도우가 종료를 받아 주지 않았어요. PC에서 직접 꺼 주세요."
        case "off": return "이 PC에서는 앱으로 끌 수 없어요."
        case "no_pin": return "화면 PIN을 켜야 쓸 수 있어요."
        case "outside": return "PC 끄기는 집 안에서만 돼요. 밖에서 끄면 다시 켤 길이 없어요."
        case "late": return "이미 끄는 중이라 취소하지 못했어요"
        default: return "PC를 종료하지 못했어요."
        }
    }

    /// v0.3.13 빌드 26 · 클로드 #890 — `/state.shutdown` 을 앱의 PC 끄기 표시에 반영한다.
    /// - `left > 0`: 카운트다운 배너(받은 시각과 함께 기억해 화면에서 1초마다 줄여 센다).
    /// - `error` 가 새로 생기면 한 번 토스트(윈도우가 종료를 거절한 까닭).
    /// - `shutdown` 이 사라지면(취소·PC 알림 취소·멈춤 키) 끄기 요청 표시를 내린다.
    private func syncShutdownState(from state: PCState) {
        // confirm 직후 늦게 도착한 옛 /state(shutdown: null)가 방금 시작한 카운트다운을 지우지 않게 잠깐 무시.
        if state.shutdownLeft == nil, Date() < shutdownGraceUntil { return }
        // cancel 직후 늦게 도착한 옛 /state(left > 0)가 방금 내린 배너를 다시 띄우지 않게 잠깐 무시.
        if (state.shutdownLeft ?? 0) > 0, !shutdownRequested, Date() < shutdownGraceUntil { return }
        let left = max(0, state.shutdownLeft ?? 0)
        if left > 0 {
            shutdownLeft = left
            shutdownLeftSyncedAt = Date()
            shutdownRequested = true
        } else if shutdownLeft != 0 {
            shutdownLeft = 0
        }
        let errorText = (state.shutdownError ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if errorText.isEmpty {
            lastShutdownStateError = ""
        } else if errorText != lastShutdownStateError {
            lastShutdownStateError = errorText
            showNotice(errorText)
        }
        if state.shutdownLeft == nil {
            // 안 세는 중(취소됐거나 끝났다).
            shutdownRequested = false
        } else if !errorText.isEmpty {
            // 윈도우가 거절해 송출이 계속되는 중 — 끄기 요청은 끝났다(연결 유지).
            shutdownRequested = false
        } else if left > 0 {
            shutdownRequested = true
        }
        // left == 0 + error 없음 → PC 가 종료 명령을 윈도우에 넘기는 중(going/done). 연결이 끊기면 홈으로.
    }

    /// v0.3.13 빌드 26 — PC 끄기 남은 초(화면에서 1초마다 계산). 0 이면 배너를 숨긴다.
    func shutdownRemaining(now: Date = Date()) -> Int {
        guard shutdownLeft > 0 else { return 0 }
        let elapsed = Int(now.timeIntervalSince(shutdownLeftSyncedAt))
        return max(0, shutdownLeft - max(0, elapsed))
    }

    /// confirm 답의 `left` 를 바로 반영한다(다음 `/state` 를 기다리지 않고 배너를 띄우기 위해).
    private func applyShutdownLeft(_ left: Int) {
        shutdownLeft = max(0, left)
        shutdownLeftSyncedAt = Date()
    }

    /// v0.3.13 빌드 26 · 클로드 #890 — PC 가 실제로 종료 명령을 받아들이는 중인지
    /// (`/state.shutdown.left == 0` 을 받았거나 화면 카운트다운이 끝났다). 이때 연결이 끊기면 홈으로 돌아간다.
    private var shutdownIsGoing: Bool {
        guard shutdownRequested else { return false }
        // `left == 0`(PC 가 윈도우에 종료를 넘기는 중) 또는 마지막으로 본 남은 초가 1초 이하.
        if let left = pcState.shutdownLeft, left <= 1 { return true }
        return shutdownRemaining() == 0
    }

    /// PC 가 꺼져 연결이 끊겼을 때: 재연결·실패 화면 대신 세션을 정리하고 홈으로 돌아간다.
    private func finishShutdownToHome() {
        guard connection != nil else { return }
        shutdownRequested = false
        disconnect()
        // 홈으로 돌아간 뒤에도 보이도록 정리 후에 띄운다(RootView 가 홈에서도 보여 준다).
        showNotice("PC가 꺼져 연결이 끝났어요")
    }

    /// PC 가 알려 준 프라이버시 가림막이 꺼진 까닭(`privacy_info.off`) → 짧은 토스트 문구.
    static func privacyOffMessage(_ code: String) -> String {
        switch code {
        case "key": return "프라이버시 가림막이 해제 단축키로 꺼졌어요"
        case "left": return "프라이버시 가림막이 꺼졌어요 (연결이 바뀜)"
        case "stopped": return "프라이버시 가림막이 꺼졌어요 (송출이 멈춤)"
        case "sleep": return "프라이버시 가림막이 꺼졌어요 (절전모드)"
        case "failed": return "프라이버시 가림막을 띄우지 못했어요"
        default: return "프라이버시 가림막이 꺼졌어요"
        }
    }

    // MARK: - v0.3.12 — 링크 재생 반복(끔 → 전체 → 한 곡 → 끔)

    /// 하단바 반복 버튼 — 상태를 UserDefaults 에 기억한다.
    func cycleMediaRepeatMode() {
        let next = mediaRepeatMode.next
        mediaRepeatMode = next
        UserDefaults.standard.set(next.rawValue, forKey: "duckcast.media.repeatMode")
        showNotice(next == .off ? "반복을 껐어요" : (next == .all ? "전체 반복" : "한 곡 반복"))
    }

    /// 영상이 끝까지 재생됐을 때(`MediaPlayerController.onPlaybackEnded`) — 반복 설정대로 처리한다.
    private func mediaPlaybackEnded() {
        guard mediaPlayer.isActive else { return }
        switch mediaRepeatMode {
        case .off:
            return
        case .one:
            mediaPlayer.replayFromStart()
        case .all:
            guard let now = pcState.playlistNow, !now.name.isEmpty else {
                // 재생목록이 없으면 한 곡 반복처럼 처음부터 다시.
                mediaPlayer.replayFromStart()
                return
            }
            if now.hasNext {
                stepPlaylist("next")
            } else {
                // 재생목록 마지막 곡 — 1번 곡부터 다시 재생.
                replayPlaylistFromFirst(name: now.name)
            }
        }
    }

    private func replayPlaylistFromFirst(name: String) {
        Task { [weak self] in
            guard let self = self else { return }
            do {
                let show = try await self.screenPlaylists(name: name)
                if show.items.isEmpty {
                    await MainActor.run { self.mediaPlayer.replayFromStart() }
                    return
                }
                _ = try await self.screenPlaylistAct(["do": "play", "name": name, "index": 0, "mark": show.mark])
                await MainActor.run {
                    self.pollState()
                    self.pollStateBurst()
                }
            } catch {
                await MainActor.run { self.mediaPlayer.replayFromStart() }
            }
        }
    }

    /// v0.3.9 · PC v0.10.7 (클로드 #842) — 앱이 백그라운드로 갈 때 시각을 적어 둔다(복귀 때 `back` 판단).
    /// v0.3.12 빌드 20 — 링크 영상(AVPlayer)이 재생 중이거나 AirPlay 외부 재생이면 잠금·다른 앱 전환에도
    /// TV 송출을 이어 간다(오디오 세션·백그라운드 유지). PC 화면 소켓(WS)·폴링은 건드리지 않는다.
    func handleAppBackground() {
        if backgroundedAt == nil { backgroundedAt = Date() }
        if mediaPlayer.handleAppBackground() {
            // 링크 영상 AirPlay 유지 경로 — 소켓·폴링·HLS 는 그대로 두고 여기서 빠진다.
            return
        }
        // 링크 영상이 없거나 멈춰 있으면 기존처럼 백그라운드 절전:
        // 오디오 세션을 놓아 iOS 가 앱을 재워 PC 화면 스트림·소리가 백그라운드에서 계속 돌지 않게 한다.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// 앱이 다시 앞으로 나왔을 때 — 2초 넘게 쉬었고 그동안 영상 조각이 끊겼으면 `why=back` 으로 소켓만 새로 연다.
    func handleAppActive() {
        // v0.3.11 빌드 18 · 클로드 #859 (규격 라) — 앱이 백그라운드에 있던 시간(초, 정수)을 기억해 둔다.
        // 다음 `/ws` 오픈 때 `&away=<초>` 로 한 번 싣고 0 으로 리셋한다.
        let wasBackgrounded = backgroundedAt != nil
        let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        if away >= 1 {
            pendingAwaySeconds += Int(away)
        }
        if wasBackgrounded {
            // v0.3.12 빌드 20 — 백그라운드에서 살려 둔 링크 영상(AirPlay) 복귀 처리:
            // 영상 레이어를 다시 붙이고 진행바·재생 버튼·반복 버튼을 현재 재생 위치로 맞춘다.
            mediaPlayer.handleAppForeground()
            // PC 화면(실시간) 모드로 돌아왔으면 백그라운드에서 놓았던 오디오 세션·소리 렌더러를 다시 잡는다.
            // (링크 영상 모드에서는 MediaPlayerController 가 자기 오디오 세션을 직접 관리한다.)
            if !mediaPlayer.isActive, pcState.mode != "media", connection != nil,
               !intentionalDisconnect, status.isConnected {
                configureAudioSession()
                player.recoverAudio()
            }
        }
        guard !intentionalDisconnect, connection != nil, status.isConnected else {
            // 소켓이 끊겼으면 다음 재연결의 openSocket 이 pendingAwaySeconds 를 싣는다.
            return
        }
        // 영상(HLS)·파일 재생 중이거나 PC 가 절전·대기·일시정지·송출 중지면 실시간 조각이 안 오는 게 정상이다.
        // v0.3.12 · 클로드 #864 — 소켓을 그대로 두는 경우엔 쌓아 둔 away 를 0 으로 되돌린다
        // (잠깐 백그라운드 갔다 왔는데 소켓이 안 끊겼으면 한참 뒤 재연결에 그 값이 붙지 않게).
        if mediaPlayer.isActive || pcState.mode == "media" || pcState.sleeping || pcState.resting || !pcState.streaming || pcPaused {
            touchFrameClock()
            pendingAwaySeconds = 0
            return
        }
        if away >= 2 && secondsSinceLastFrame() >= 2.0 {
            reopenSocketAfterRestart(why: "back")
            return
        }
        pendingAwaySeconds = 0
    }

    /// v0.3.9 — 아이패드 도구 사이드바를 접어 달라는 타격(PlayerScreen 이 받아 `sidebarOpen = false`).
    func requestSidebarCollapse() {
        sidebarCollapseTick &+= 1
    }

    /// 밖에서 쓰기 남은 시간(초) — 받은 시각부터 흘러간 시간을 빼서 화면에서 1초마다 센다.
    func outsideControlRemaining(now: Date = Date()) -> Int {
        guard outsideControlLeft > 0 else { return 0 }
        let elapsed = Int(now.timeIntervalSince(outsideControlSyncedAt))
        return max(0, outsideControlLeft - max(0, elapsed))
    }

    /// `/state.door`(phase·left·most·can)를 앱의 '밖에서 쓰기' 상태에 반영한다.
    /// v0.3.6 · #809 — `door` 는 집·밖 모두에 내려온다(`/state.outside` 는 밖에서 들어온 앱에만).
    /// 주소와 코드는 `/state` 에 없고 `POST /outside` 답에만 있으므로 열려 있을 때 따로 받아 온다.
    private func syncOutsideControl(from state: PCState) {
        let previousPhase = outsideControlPhase
        if outsideControlCan != state.doorCan { outsideControlCan = state.doorCan }
        // v0.3.7 · PC v0.10.5 (규격 가) — can 이 false 인 까닭(why)을 /state 에서 바로 받는다.
        if outsideControlWhy != state.doorWhy { outsideControlWhy = state.doorWhy }
        let left = state.doorLeft > 0 ? state.doorLeft : (state.isOutside ? state.outsideLeft : 0)
        let most = state.doorMost > 0 ? state.doorMost : (state.isOutside ? state.outsideMost : 0)
        if outsideControlMost != most { outsideControlMost = most }
        if outsideControlLeft != left {
            outsideControlLeft = left
            outsideControlSyncedAt = Date()
        }
        var phase = state.doorPhase.isEmpty ? (state.isOutside ? "open" : "off") : state.doorPhase
        if phase == "opening" && outsideControlPhase == "open" && !outsideControlAddress.isEmpty {
            // 이미 열린 것을 받았으면 오래된 /state 가 되돌리지 않게.
            phase = "open"
        }
        if outsideControlPhase != phase { outsideControlPhase = phase }
        if phase == "off" {
            if outsideControlLeft != 0 { outsideControlLeft = 0 }
            if outsideControlMost != 0 { outsideControlMost = 0 }
            if !outsideControlAddress.isEmpty { outsideControlAddress = "" }
            if !outsideControlCode.isEmpty { outsideControlCode = "" }
            if !outsideControlLink.isEmpty { outsideControlLink = "" }
            if !outsideControlStep.isEmpty { outsideControlStep = "" }
        }
        // 여는 중(opening) → 열림(open)이 되었거나, 열려 있는데 주소·코드를 아직 모르면 한 번 받아 온다.
        // v0.3.9 — 주소는 있는데 코드만 빈 경우(아직 안 받았거나 코드를 쓴 뒤 새 코드 전)에도 다시 받아 온다.
        //          단, 코드를 이미 쓴 뒤(`used`)에는 코드가 비어 있는 게 정상이라 더 묻지 않는다.
        // v0.3.10 · 클로드 #846-1 — 밖으로 들어온 앱(`connection.isOutside`)은 주소·코드를 받지 않으므로
        //          3초마다 `/outside` 를 다시 묻지 않는다(필요하면 카드를 펴거나 새로고침 버튼을 누를 때만).
        //          집 와이파이가 아닌데 집 주소로 붙은 앱(PC 가 `note` 만 줌)도 코드가 계속 비므로 3초 재요청을 멈춘다.
        if phase == "open" {
            let needCode = outsideControlCode.isEmpty && !outsideControlUsed
            let missing = outsideControlAddress.isEmpty || needCode
            let outsideApp = connection?.isOutside == true
            let toldNotHome = needCode && !outsideControlHint.isEmpty
            let skipRetry = outsideApp || toldNotHome
            if phase != previousPhase || (!skipRetry && missing && Date().timeIntervalSince(lastOutsideStateFetchAt) > 3) {
                refreshOutsideState()
            }
        }
        // v0.3.6 · #812 — 여는 데 실패해 /state.door 가 먼저 off 로 바뀌면, 2초 물음을 멈추기 전에
        // `POST /outside d=state` 를 한 번 불러 실패 까닭(`error`)을 받아 둔다.
        if previousPhase == "opening" && phase == "off" {
            refreshOutsideState()
        }
        updateOutsidePhasePolling()
    }

    /// v0.3.6 · #809 — `phase == opening` 동안 `POST /outside d=state` 를 2초마다 묻는다(여는 데 2~3분).
    /// 다시 `off` 가 되면 답의 `error` 에 실패 까닭이 들어 있다.
    private func updateOutsidePhasePolling() {
        let opening = pcState.hasOutsideAPI && outsideControlPhase == "opening" && !intentionalDisconnect && connection != nil
        if opening {
            if outsidePhaseTimer == nil {
                let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                    self?.refreshOutsideState()
                }
                RunLoop.main.add(timer, forMode: .common)
                outsidePhaseTimer = timer
            }
        } else {
            stopOutsidePhasePolling()
        }
    }

    private func stopOutsidePhasePolling() {
        outsidePhaseTimer?.invalidate()
        outsidePhaseTimer = nil
    }

    /// v0.3.6 · PC v0.10.4 (#807-7) — `POST /outside d=state`: 밖에서 쓰기 상태와 주소·코드를 받는다.
    func refreshOutsideState(quiet: Bool = true) {
        // v0.3.15 빌드 32 · PC v0.10.15 — 일시정지·보기만 동안에는 `/outside` 가 423/403 으로 막혀 있다.
        guard !intentionalDisconnect, !pcPaused, !pcState.viewOnly, pcState.hasOutsideAPI, let connection = connection else { return }
        if outsideStateFetching {
            // v0.3.6 · #812 — 이미 묻는 중이면 끝난 뒤 한 번 더 묻도록 표시만 남긴다(실패 까닭을 놓치지 않게).
            outsideStateRefreshPending = true
            return
        }
        let token = self.token
        outsideStateFetching = true
        lastOutsideStateFetchAt = Date()
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/outside",
                                                      form: ["d": "state"], token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.outsideStateFetching = false
                    guard self.connection?.id == connection.id else { return }
                    self.applyOutsideResponse(json)
                    self.runPendingOutsideRefresh()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.outsideStateFetching = false
                    if !quiet { self.showNotice(DuckCastSession.describe(error)) }
                    self.runPendingOutsideRefresh()
                }
            }
        }
    }

    /// v0.3.6 · #812 — 묻는 중이라 미뤄 둔 `POST /outside d=state` 재요청을 한 번 실행한다.
    private func runPendingOutsideRefresh() {
        guard outsideStateRefreshPending else { return }
        outsideStateRefreshPending = false
        guard !intentionalDisconnect, pcState.hasOutsideAPI, connection != nil else { return }
        refreshOutsideState()
    }

    /// `POST /outside d=open min=15|30|60|240` — 집 안 와이파이의 앱만(PC 가 밖에서 들어온 앱은 거절한다).
    func openOutside(minutes: Int) {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        outsideControlBusy = true
        outsideControlNote = nil
        outsideStateFetching = false
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/outside",
                                                      form: ["d": "open", "min": String(minutes)], token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.outsideControlBusy = false
                    guard self.connection?.id == connection.id else { return }
                    self.applyOutsideResponse(json, showError: true)
                    self.pollState()
                    self.pollStateBurst()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.outsideControlBusy = false
                    self.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    /// `POST /outside d=close` — 열려 있는 밖 주소를 닫는다(밖에서 들어온 앱도 닫기만은 된다).
    func closeOutside() {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        outsideControlBusy = true
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/outside",
                                                      form: ["d": "close"], token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.outsideControlBusy = false
                    guard self.connection?.id == connection.id else { return }
                    self.applyOutsideResponse(json, showError: true)
                    self.pollState()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.outsideControlBusy = false
                    self.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    /// `POST /outside d=code` — 새 8자리 코드를 받는다(집 안 와이파이의 앱만).
    func requestNewOutsideCode() {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        outsideControlBusy = true
        outsideControlNote = nil
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/outside",
                                                      form: ["d": "code"], token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.outsideControlBusy = false
                    guard self.connection?.id == connection.id else { return }
                    self.applyOutsideResponse(json, showError: true)
                    self.pollState()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.outsideControlBusy = false
                    self.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    /// `POST /outside` 답(`phase`, `address`, `code`, `left`, `most`, `error`, `step`, `used`, `note`)을 상태에 반영한다.
    private func applyOutsideResponse(_ json: [String: Any], showError: Bool = false) {
        let errorText = (json["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ok = (json["ok"] as? Bool) ?? errorText.isEmpty
        if !errorText.isEmpty {
            outsideControlNote = errorText
            if showError { showNotice(errorText) }
        } else if ok {
            outsideControlNote = nil
        }
        if let phase = json["phase"] as? String, !phase.isEmpty {
            if outsideControlPhase != phase { outsideControlPhase = phase }
        }
        if let left = (json["left"] as? NSNumber)?.intValue {
            outsideControlLeft = max(0, left)
            outsideControlSyncedAt = Date()
        }
        if let most = (json["most"] as? NSNumber)?.intValue {
            outsideControlMost = max(0, most)
        }
        if let address = json["address"] as? String {
            // v0.3.9 — PC 가 빈 문자열을 주면(문이 닫히는 중 등) 그대로 비운다.
            outsideControlAddress = address
        }
        if let code = json["code"] as? String {
            // v0.3.9 — 코드를 쓴 뒤 PC 는 `code: ""` 를 준다(예전에는 빈 문자열을 무시해 쓴 코드를 계속 보여 줬다).
            outsideControlCode = code
        }
        if let link = json["link"] as? String {
            // v0.3.9 · PC v0.10.7 — QR 에 그대로 넣을 주소(`""` 이면 쓴 코드라 QR 없음).
            outsideControlLink = link
        }
        if let can = json["can"] as? Bool {
            outsideControlCan = can
        }
        // v0.3.6 · #809 — 여는 중 진행 문구(`step`), 코드를 이미 썼는지(`used`), 안 열릴 때의 안내(`note`).
        if let step = json["step"] as? String {
            outsideControlStep = step
        }
        if let used = json["used"] as? Bool {
            outsideControlUsed = used
        }
        if let note = json["note"] as? String {
            outsideControlHint = note
        } else if ok && errorText.isEmpty && outsideControlPhase != "opening" {
            outsideControlHint = ""
        }
        if outsideControlPhase == "off" {
            outsideControlLeft = 0
            outsideControlMost = 0
            outsideControlAddress = ""
            outsideControlCode = ""
            outsideControlLink = ""
            outsideControlStep = ""
            if ok && errorText.isEmpty {
                outsideControlUsed = false
                outsideControlHint = ""
            }
        }
        if !ok, errorText.isEmpty, showError {
            showNotice("외부 연결을 바꾸지 못했어요.")
        }
        updateOutsidePhasePolling()
    }

    // MARK: - v0.3.15 빌드 32 · PC v0.10.15 — 접속 기기 다루기 · 허용 작업 끄기

    /// `POST /outside d=device id=<id> do=view|control|pause|resume|kick`
    /// - 집 안 와이파이의 앱은 모든 기기를 올리고 내릴 수 있고, 밖에서 들어온 앱은 지금 조종 중인 기기만 내릴 수 있다
    ///   (`control`·`resume` 은 밖이면 PC 가 `home_only` 로 거절한다).
    /// - `me == true` 인 줄(내 기기)을 끊으면 PC 가 이 연결을 바로 닫는다 — 확인 뒤 끊고 홈으로 돌아온다.
    func changeDevice(_ device: PCConnectedDevice, action: String) {
        guard !uiLocked, let connection = connection else { return }
        guard deviceActionBusyId == nil else { return }
        let token = self.token
        deviceActionBusyId = device.id
        let targetId = device.id
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/outside",
                                                      form: ["d": "device", "id": targetId, "do": action], token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.deviceActionBusyId = nil
                    guard self.connection?.id == connection.id else { return }
                    self.applyDeviceActionResponse(json, action: action, device: device)
                    self.pollState()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.deviceActionBusyId = nil
                    self.showNotice(DuckCastSession.describe(error))
                    self.pollState()
                }
            }
        }
    }

    /// `d=device` 답(`{ok, devices}` 또는 `{ok:false, reason, error}`)을 앱 상태에 반영한다.
    private func applyDeviceActionResponse(_ json: [String: Any], action: String, device: PCConnectedDevice) {
        let ok = json["ok"] as? Bool ?? false
        guard ok else {
            let reason = json["reason"] as? String ?? ""
            let message = json["error"] as? String ?? ""
            showNotice(DuckCastSession.deviceReasonMessage(reason, fallback: message))
            return
        }
        if let devices = PCState.parseConnectedDevices(json["devices"]) {
            var merged = pcState
            merged.connectedDevices = devices
            merged.connectedDeviceCount = devices.count
            pcState = merged
        }
        if action == "kick", device.isMe {
            // 내 기기(me)를 내가 끊었다 — PC 가 이 연결의 자리를 지웠으니 안내하고 홈으로 돌아간다.
            disconnect(requestScan: false, clearOutsideSession: true)
            showNotice("이 기기를 끊었어요. 다시 들어오려면 PC에서 새 코드를 받아야 해요.")
            return
        }
        let name = device.displayName.isEmpty ? device.kindLabel : device.displayName
        switch action {
        case "view": showNotice("\(name)을(를) 보기만으로 바꿨어요")
        case "control": showNotice("\(name)을(를) 조종할 수 있게 했어요")
        case "pause": showNotice("\(name)을(를) 잠시 멈췄어요")
        case "resume": showNotice("\(name)을(를) 다시 켰어요")
        case "kick": showNotice("\(name)을(를) 끊었어요")
        default: break
        }
    }

    /// `POST /outside d=jobs_off` — PC 에서 켜 둔 허용 작업을 끈다(켜기는 PC 에서만 된다).
    func offAllowedJobs() {
        guard !uiLocked, let connection = connection, !jobsBusy else { return }
        let token = self.token
        jobsBusy = true
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/outside",
                                                      form: ["d": "jobs_off"], token: token)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.jobsBusy = false
                    guard self.connection?.id == connection.id else { return }
                    let ok = json["ok"] as? Bool ?? false
                    if ok {
                        var merged = self.pcState
                        if let jobs = json["jobs"] as? [String: Any] {
                            merged.doorJobs = PCState.parseDoorJobs(jobs)
                            merged.hasDoorJobs = true
                        } else {
                            merged.doorJobs = PCDoorJobs()
                        }
                        self.pcState = merged
                        self.showNotice("허용 작업을 껐어요")
                    } else {
                        let reason = json["reason"] as? String ?? ""
                        let message = json["error"] as? String ?? ""
                        self.showNotice(DuckCastSession.deviceReasonMessage(reason, fallback: message))
                    }
                    self.pollState()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.jobsBusy = false
                    self.showNotice(DuckCastSession.describe(error))
                    self.pollState()
                }
            }
        }
    }

    /// 기기 다루기가 거절된 까닭(`no_device`·`web_off`·`home_only`·`pc_only`·`bad_request` …) → 짧은 한국어 안내.
    static func deviceReasonMessage(_ reason: String, fallback: String) -> String {
        let text = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        switch reason {
        case "no_device": return "그 기기는 이미 나갔어요."
        case "web_off": return "PC에서 [조종 허용]을 먼저 켜 주세요."
        case "home_only": return "집 와이파이에 있는 앱이나 PC에서만 할 수 있어요."
        case "pc_only": return "PC에서만 할 수 있어요."
        case "view_only": return viewOnlyMessage
        case "paused": return "PC에서 이 기기를 잠시 멈췄어요. 다시 켜 주면 바로 이어져요."
        case "bad_request": return "지금은 할 수 없는 요청이에요."
        default: return "기기를 바꾸지 못했어요."
        }
    }

    /// v0.3.15 빌드 32 · PC v0.10.15 — 이 앱이 보기만(`403 view_only`)으로 묶였을 때 보여 줄 안내(PC `DEVICE_WORDS['view_only']`).
    static let viewOnlyMessage = "지금은 보기만 할 수 있어요. 조종하려면 PC에서 이 기기의 조종을 켜 주세요."

    // MARK: - v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — 한 줄 대화(외부 연결이 열려 있는 동안만)

    /// 한 줄 대화 메시지(최근 50개 · PC 메모리에만 있고 닫으면 사라진다).
    @Published var chatItems: [PCChatItem] = []
    /// 지금 대화 방 번호(`/state.chat.room`). 바뀌면 새로 연 것이니 `since=0` 부터 다시 받는다.
    @Published var chatRoom: String = ""
    /// 보내는 중(두 번 눌러 두 번 보내지 않게).
    @Published var chatSending = false
    private var chatTimer: Timer?
    private var chatSince = 0
    private var chatPollInFlight = false
    /// v0.3.14 빌드 28 · 클로드 `#898` — 보내기가 실패하면 성공할 때까지 같은 글 번호(`id`)를 다시 쓴다(PC 가 한 번만 받는다).
    private var pendingChatId: String? = nil
    /// v0.3.14 빌드 31 · 클로드 `#902` — `pendingChatId` 를 만든 때의 글. **똑같은 글을 다시 보낼 때만** 그 `id` 를 쓴다.
    /// 실패한 첫 글이 실제로는 PC 에 닿았는데 내용을 고쳐 같은 `id` 로 보내면 PC 가 중복으로 보고 버린다 → 글이 바뀌면 새 `id`.
    private var pendingChatText: String? = nil

    /// 지금 한 줄 대화를 쓸 수 있는지 — PC v0.10.13+(`/state.api.chat == 1`)이고 `/state.chat.open == true` 일 때만.
    var chatAvailable: Bool {
        guard pcState.hasChatAPI, let info = pcState.chatState else { return false }
        return info.open
    }

    /// `/state.api.chat`·`/state.chat` 변화를 반영한다 — 열려 있으면 1초 폴링 시작, 닫히면 멈추고 비운다.
    private func syncChat(from state: PCState) {
        guard state.hasChatAPI, let info = state.chatState, info.open else {
            stopChatPolling(clear: true)
            return
        }
        if info.room != chatRoom {
            // 방이 바뀌면 새로 연 것 — `since=0` 부터 다시 받는다.
            chatRoom = info.room
            chatSince = 0
            if !chatItems.isEmpty { chatItems = [] }
            // v0.3.14 빌드 31 — 새 방에는 지난 방의 글 번호(`id`)를 이어 쓰지 않는다.
            pendingChatId = nil
            pendingChatText = nil
        }
        if chatTimer == nil {
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.pollChat()
            }
            RunLoop.main.add(timer, forMode: .common)
            chatTimer = timer
            pollChat()
        }
    }

    private func stopChatPolling(clear: Bool) {
        chatTimer?.invalidate()
        chatTimer = nil
        chatPollInFlight = false
        if clear {
            chatSince = 0
            if !chatRoom.isEmpty { chatRoom = "" }
            if !chatItems.isEmpty { chatItems = [] }
            // v0.3.14 빌드 31 — 대화가 닫히면 실패했던 글 번호(`id`)도 잊는다(다음에 새 방에서 새 id).
            pendingChatId = nil
            pendingChatText = nil
        }
    }

    /// `GET /api/chat?since=N` — 새 한 줄만 받아 이어 붙인다.
    private func pollChat() {
        guard !intentionalDisconnect, chatAvailable, !chatPollInFlight, !pcPaused,
              let connection = connection, let token = token else { return }
        chatPollInFlight = true
        let since = chatSince
        let room = chatRoom
        Task { [weak self] in
            do {
                let result = try await DuckCastAPI.chat(connection: connection, token: token, since: since)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.chatPollInFlight = false
                    guard self.connection?.id == connection.id, self.chatAvailable, self.chatRoom == room else { return }
                    self.mergeChatResult(result)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.chatPollInFlight = false
                }
            }
        }
    }

    /// `POST /api/chat {"text","id"}` — 한 줄을 보낸다. 같은 `id` 로 다시 보내면 PC 가 한 번만 받는다.
    /// v0.3.14 빌드 28 · 클로드 `#898` — 실패하면 같은 `id` 를 기억해 두고(성공 시에만 새로 만든다),
    /// 성공 여부(`Bool`)를 돌려줘 호출한 쪽이 실패 때 입력칸 글을 지우지 않게 한다.
    @discardableResult
    func sendChat(_ raw: String) async -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard chatAvailable else {
            showNotice("한 줄 대화는 외부 연결이 열려 있을 때만 쓸 수 있어요")
            return false
        }
        guard !text.isEmpty else { return false }
        // v0.3.15 빌드 32 · PC v0.10.15 — 일시정지 중에는 한 줄 대화도 423 paused 로 막힌다.
        if pcPaused {
            showNotice("PC에서 일시정지됐어요 · 재개를 기다리는 중이에요")
            return false
        }
        guard text.count <= 300 else {
            showNotice("한 줄은 300자까지 보낼 수 있어요")
            return false
        }
        guard !chatSending, !uiLocked, let connection = connection, let token = token else { return false }
        chatSending = true
        // v0.3.14 빌드 31 · 클로드 `#902` — 실패 뒤 **똑같은 글**을 다시 보낼 때만 같은 `id`(PC 가 한 번만 받는다).
        // 글이 한 글자라도 바뀌면 새 `id` — 첫 글이 실제로 PC 에 닿았어도 고친 글이 중복으로 버려지지 않는다.
        if pendingChatId == nil || pendingChatText != text {
            pendingChatId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            pendingChatText = text
        }
        let messageId = pendingChatId ?? ""
        let connectionId = connection.id
        let room = chatRoom
        do {
            let result = try await DuckCastAPI.sendChat(connection: connection, token: token, text: text, id: messageId)
            let accepted: Bool = await MainActor.run {
                self.chatSending = false
                guard self.connection?.id == connectionId, self.chatRoom == room else { return false }
                if result.ok {
                    self.pendingChatId = nil
                    self.pendingChatText = nil
                    self.mergeChatResult(result)
                    return true
                }
                self.showNotice(DuckCastSession.chatReasonMessage(result.reason, fallback: result.error))
                return false
            }
            return accepted
        } catch {
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.chatSending = false
                let message = DuckCastSession.describe(error)
                if !message.isEmpty { self.showNotice(message) }
            }
            return false
        }
    }

    /// 받은 한 줄들을 `n` 번호 순서로 합친다(최근 50개). 방 번호가 바뀌었으면 새로 시작한다.
    private func mergeChatResult(_ result: DuckCastAPI.ChatResult) {
        if !result.room.isEmpty, result.room != chatRoom {
            chatRoom = result.room
            chatSince = 0
            chatItems = []
            pendingChatId = nil
            pendingChatText = nil
        }
        if result.n > chatSince { chatSince = result.n }
        if !result.items.isEmpty {
            var map: [Int: PCChatItem] = [:]
            for item in chatItems { map[item.n] = item }
            for item in result.items { map[item.n] = item }
            chatItems = Array(map.values.sorted { $0.n < $1.n }.suffix(50))
        }
    }

    /// 한 줄 대화가 거절된 까닭(`too_long`·`empty`·`too_fast`·`closed`) → 사람에게 보여 줄 글.
    static func chatReasonMessage(_ reason: String, fallback: String) -> String {
        let text = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        switch reason {
        case "too_long": return "한 줄은 300자까지 보낼 수 있어요"
        case "empty": return "보낼 글을 적어 주세요"
        case "too_fast": return "너무 빨리 보냈어요. 잠시 뒤 다시 보내 주세요"
        case "closed": return "외부 연결이 닫혀서 한 줄 대화를 쓸 수 없어요"
        default: return "한 줄을 보내지 못했어요"
        }
    }

    /// 앱이 링크를 시작했을 때 부른다 — PC `/state.play` 가 `fromPlayId` 보다 커지면 그 영상의 주소로 확정한다.
    func notePlayedURL(_ url: String, fromPlayId: Int) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingPlayURL = trimmed
        pendingBasePlayId = fromPlayId
        currentPlayURL = trimmed
        // v0.3.14 — 앱에서 링크를 바로 재생할 때마다 `최근 재생`(최대 5개 · 최신순)에 자동 기록한다.
        recordRecentPlayed(url: trimmed)
        // 레이스 — 응답이 오기 전에 이미 새 play 번호를 받아 두었을 수 있어 그대로 두고,
        // 다음 /state 에서 `state.playId > fromPlayId` 이면 확정한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            if self?.pendingPlayURL == trimmed { self?.pendingPlayURL = nil }
        }
    }

    private func matchClipURL(for title: String) -> String {
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return "" }
        if let item = clipItems.first(where: { $0.title == key && !$0.url.isEmpty }) {
            return item.url
        }
        return urlByTitle[key] ?? ""
    }

    private func rememberURL(_ url: String, title: String) {
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty, !key.isEmpty else { return }
        if urlByTitle[key] != url {
            if urlByTitle.count >= 300 { urlByTitle.removeAll() }
            urlByTitle[key] = url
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
                if self.externalOutputMode == .tvOnly {
                    // `TV만` — 예전처럼 아이패드 화면은 마우스 패드·리모컨으로 쓴다.
                    if !self.touchpadMode {
                        self.touchpadMode = true
                        self.touchpadForcedByTV = true
                    }
                    self.showNotice("TV로 보내는 중 — 아이패드를 마우스 패드처럼 써 주세요")
                } else {
                    // `둘 다` — 아이패드는 지금과 같은 화면 그대로, TV 에는 PC 화면만 함께 보낸다.
                    self.showNotice("TV로 보내는 중 — TV에는 PC 화면만, 아이패드는 지금 화면 그대로예요")
                }
            } else if self.touchpadForcedByTV {
                self.touchpadForcedByTV = false
                if self.touchpadMode { self.touchpadMode = false }
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    /// v0.3.12 빌드 22 — TV 출력 방식(`둘 다` · `TV만` · `끄기`)을 바꾸고 기억한다.
    func setExternalOutputMode(_ newMode: ExternalOutputMode) {
        guard externalOutputMode != newMode else { return }
        externalOutputMode = newMode
        UserDefaults.standard.set(newMode.rawValue, forKey: "duckcast.externalOutputMode")
        externalDisplay.outputModeChanged()
        switch newMode {
        case .both:
            showNotice("TV·아이패드에 함께 보내요")
        case .tvOnly:
            showNotice("TV에만 보내요 — 아이패드는 마우스 패드로 써요")
        case .off:
            showNotice("TV로 보내지 않아요")
        }
    }

    /// v0.3.12 빌드 22 — 왼쪽 위 메뉴의 마우스 패드 켜기/끄기. 사용자가 직접 바꿨으니 TV 가 강제로 켠 표시를 지운다.
    func toggleTouchpadMode() {
        touchpadForcedByTV = false
        touchpadMode.toggle()
    }

    func refreshExternalDisplay() {
        externalDisplay.refresh()
    }

    /// v0.3.12 빌드 21 — 외부 디스플레이 씬 진단 1줄을 받는다(`ExternalDisplayManager`).
    func updateExternalSceneDiagnostic(_ text: String) {
        if externalSceneDiagnostic != text { externalSceneDiagnostic = text }
    }

    // MARK: - 조작 감지(저지연)

    /// 화면 터치·패드 이동·클릭·스크롤·키보드 입력 때 부른다. 1초 동안 초저지연 모드.
    func noteUserInteraction() {
        player.noteInteraction()
    }

    // MARK: - 제어 명령

    private func send(_ command: [String: Any]) {
        guard !uiLocked else { return }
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
        // v0.3.15 빌드 32 · PC v0.10.15 — PC 가 이 기기를 보기만(403 view_only)으로 묶어 둔 경우.
        if pcState.viewOnly { return DuckCastSession.viewOnlyMessage }
        if pcState.controlLocked {
            if let revoked = controlRevokedHint { return revoked }
            return "PC에서 꺼 두었어요. PC에서 켜 주세요"
        }
        // v0.3.14 — PC 단축키(Win+Shift+Q 등)로 조종이 해제된 직후에는 그 단축키를 짚어 준다.
        if let revoked = controlRevokedHint, pcState.controlApp {
            return revoked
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
        guard !uiLocked else { return }
        guard on else {
            turnOffControl()
            return
        }
        // v0.3.15 빌드 32 · PC v0.10.15 — 보기만 모드에서는 이 앱이 스스로 조종을 켜지 못한다(PC 에서 올려야 한다).
        if pcState.viewOnly {
            showNotice(DuckCastSession.viewOnlyMessage)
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
            showNotice(controlRevokedHint ?? "PC에서 꺼 두었어요. PC에서 켜 주세요")
            return
        }
        // v0.3.14 — PC 단축키(Win+Shift+Q 등)로 해제된 직후라면 그 단축키를 먼저 알려 준다.
        // (그래도 기존처럼 PC 에 다시 허락을 묻는 흐름은 그대로 진행한다 — 보안 규칙 변화 없음.)
        if let revoked = controlRevokedHint {
            showNotice(revoked)
        }
        startControlAuthFlow()
    }

    private func turnOffControl() {
        controlEnabled = false
        restoreControlWanted = false
        mediaControlWanted = false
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
        guard !uiLocked else { return }
        noteUserInteraction()
        // PC 가 조종을 허락하지 않았으면 이동도 보내지 않는다(거절 안내가 줄줄이 뜨지 않게).
        guard controlEnabled, status.isConnected, pcState.controlAllowed else { return }
        send(["t": "m", "x": x, "y": y])
    }

    func click(x: Double, y: Double, right: Bool) {
        guard !uiLocked else { return }
        noteUserInteraction()
        guard requireControl() else { return }
        if right {
            send(["t": "c", "x": x, "y": y, "b": "right"])
        } else {
            // v0.10.0 — 글 쓰는 곳을 눌렀는지 PC 가 같은 소켓으로 {"typing": true} 로 알려 준다.
            // v0.3.4 · PC v0.10.3 — `kb:2` 면 그 입력칸에 적혀 있던 글까지 `field.text` 로 함께 받는다.
            send(["t": "c", "x": x, "y": y, "b": "left", "kb": 2])
        }
    }

    /// v0.3.12 · PC v0.10.10 (클로드 #867 규격 가) — 마우스 휠 클릭(가운데 단추) `b:"middle"`.
    func middleClick(x: Double, y: Double) {
        guard !uiLocked else { return }
        noteUserInteraction()
        guard requireControl() else { return }
        send(["t": "c", "x": x, "y": y, "b": "middle"])
    }

    func dragDown(x: Double, y: Double) {
        guard !uiLocked else { return }
        noteUserInteraction()
        guard requireControl() else { return }
        send(["t": "d", "x": x, "y": y, "b": "left"])
    }

    func dragUp(x: Double, y: Double) {
        guard !uiLocked else { return }
        noteUserInteraction()
        guard controlEnabled, status.isConnected, pcState.controlAllowed else { return }
        send(["t": "u", "x": x, "y": y, "b": "left", "kb": 2])
    }

    func wheel(dx: Double, dy: Double, fine: Bool = false) {
        guard !uiLocked else { return }
        noteUserInteraction()
        guard controlEnabled, status.isConnected, pcState.controlAllowed else { return }
        if abs(dy) >= abs(dx) {
            send(fine ? ["t": "w", "dy": dy, "fine": 1] : ["t": "w", "dy": dy])
        } else {
            send(fine ? ["t": "w", "dx": dx, "fine": 1] : ["t": "w", "dx": dx])
        }
    }

    func sendKey(_ name: String) {
        guard !uiLocked else { return }
        noteUserInteraction()
        guard requireControl() else { return }
        send(["t": "k", "k": name])
    }

    func sendText(_ text: String) {
        guard !uiLocked else { return }
        noteUserInteraction()
        guard !text.isEmpty, controlEnabled, status.isConnected else { return }
        if !pcState.controlAllowed {
            showNotice(controlHint())
            return
        }
        // PC `TEXT_LIMIT` 는 200자씩 — 긴 글은 200자씩 나눠 보낸다.
        let full = String(text.prefix(500))
        var start = full.startIndex
        while start < full.endIndex {
            let end = full.index(start, offsetBy: 200, limitedBy: full.endIndex) ?? full.endIndex
            send(["t": "s", "s": String(full[start..<end])])
            start = end
        }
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
                        let list = PCWindow.list(from: json)
                        self.windows = list
                        // v0.3.4 · PC v0.10.3 — `max` (없으면 옛 PC 판이라 2개).
                        if let maxValue = (json["max"] as? NSNumber)?.intValue, maxValue > 0 {
                            self.windowMax = maxValue
                        } else {
                            self.windowMax = 2
                        }
                        // 지금 보내고 있는 창이 있으면 그 차례를 골라 둔 상태로 맞춘다.
                        let sent = list.filter { ($0.sent ?? 0) > 0 }.sorted { ($0.sent ?? 0) < ($1.sent ?? 0) }
                        if !sent.isEmpty {
                            self.selectedWindowIDs = sent.map { $0.id }
                            self.soundWindowID = list.first(where: { $0.sound })?.id ?? sent.first?.id
                        } else {
                            let ids = Set(list.map { $0.id })
                            self.selectedWindowIDs = self.selectedWindowIDs.filter { ids.contains($0) }
                            if let sound = self.soundWindowID, !self.selectedWindowIDs.contains(sound) {
                                self.soundWindowID = self.selectedWindowIDs.first
                            }
                        }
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

    // MARK: - v0.3.4 — 창 여러 개 고르기(최대 4개 · PC v0.10.3)

    func toggleWindowSelection(_ id: String) {
        guard !uiLocked else { return }
        if let index = selectedWindowIDs.firstIndex(of: id) {
            selectedWindowIDs.remove(at: index)
            if soundWindowID == id {
                soundWindowID = selectedWindowIDs.first
            }
            return
        }
        if selectedWindowIDs.count >= windowMax {
            showNotice("창은 \(windowMax)개까지 고를 수 있어요.")
            return
        }
        selectedWindowIDs.append(id)
        if soundWindowID == nil || !(selectedWindowIDs.contains(soundWindowID ?? "")) {
            soundWindowID = selectedWindowIDs.first
        }
    }

    func setSoundWindow(_ id: String) {
        guard selectedWindowIDs.contains(id) else { return }
        soundWindowID = id
    }

    func sendSelectedWindows() {
        let ids = selectedWindowIDs
        guard !ids.isEmpty else {
            showNotice("보낼 창을 먼저 골라 주세요.")
            return
        }
        chooseWindow("pick", ids: ids, soundID: soundWindowID)
    }

    /// v0.3.4 — PC 화면 송출 설정(`POST /screen-settings`: res·fps·quality).
    func setScreenSetting(_ key: String, _ value: String) {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        Task { [weak self] in
            do {
                let json = try await DuckCastAPI.post(connection: connection, path: "/screen-settings",
                                                      form: [key: value], token: token)
                DispatchQueue.main.async {
                    guard let self = self, self.connection?.id == connection.id else { return }
                    if json["ok"] as? Bool ?? false {
                        if let screen = json["screen"] as? [String: Any] {
                            var state = self.pcState
                            PCState.applyScreen(screen, to: &state)
                            self.pcState = state
                        }
                        if let text = json["text"] as? String, !text.isEmpty { self.showNotice(text) }
                        self.pollState()
                        self.pollStateBurst()
                    } else {
                        self.showNotice(json["error"] as? String ?? "PC 화면 설정을 바꾸지 못했어요.")
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    /// v0.3.6 · PC v0.10.4 (#807-2) — `POST /screen-settings sound_to=device|both`.
    /// device 면 PC 스피커는 끄고 수신 기기(아이패드·TV)에서만 소리가 난다.
    /// 안 되는 까닭은 `/state.screen.sound_to_note` 로 온다.
    func setSoundToDevice(_ on: Bool) {
        setScreenSetting("sound_to", on ? "device" : "both")
    }

    // MARK: - 새로고침 · 재생목록 넘기기(v0.3.1)

    /// 사이드바 상단 [새로고침] — 연결돼 있으면 **다시 로그인하지 않고** 스트림(WebSocket)만 새로 붙이고
    /// `/state`·창 목록을 바로 다시 불러온다(제어 권한·토글은 그대로 둔다).
    /// 끊기거나 실패한 상태일 때만 처음부터 다시 연결(`retry`)한다.
    /// 재생목록 카드는 `refreshTick` 이 오르면 스스로 다시 불러온다.
    func refreshAll() {
        guard !uiLocked, connection != nil else { return }
        // v0.3.8 — 앱을 껐다 켠 것과 같게 남은 상태를 모두 버리고 처음부터 다시 붙는다.
        // (예전에는 연결된 상태에서 소켓만 다시 열어, 실패한 HLS 아이템·묶인 토큰·반쯤 죽은 URLSession 이
        //  그대로 남아 새로고침으론 안 되고 앱을 껐다 켜야 풀리는 일이 있었다.)
        hardReconnect(reason: "새로고침했어요")
        refreshTick += 1
    }

    /// PC 재생목록의 다음/이전(v0.6.7+ `POST /playlist` 8765) — 화면 PIN 세션만으로 된다(파일 PIN 불필요).
    /// PC 가 TV 로 보고 있을 때는 PC 가 거절한다(그건 파일 8766 쪽 `do=next/prev` 가 맡는다).
    func stepPlaylist(_ direction: String) {
        guard !uiLocked, direction == "next" || direction == "prev" else { return }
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

    func chooseWindow(_ how: String, id: String = "", ids: [String] = [], soundID: String? = nil) {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        // v0.3.3 · PC v0.10.2 — 영상 재생 중 전체 화면·창 고르기(영상 플레이어를 닫고 바로 전환).
        // v0.3.4 — 영상 중이면 먼저 PIN 만으로 `/view-link d=screen` (허락 불필요).
        let switchingFromMedia = pcState.mode == "media" && (how == "full" || how == "pick")
        let controlOn = controlEnabled
        Task { [weak self] in
            do {
                if switchingFromMedia {
                    let screen = try await DuckCastAPI.post(connection: connection, path: "/view-link",
                                                            form: ["d": "screen"], token: token)
                    if !(screen["ok"] as? Bool ?? false) {
                        let message = screen["error"] as? String ?? "영상 재생을 멈추지 못했어요."
                        DispatchQueue.main.async { [weak self] in self?.showNotice(message) }
                        return
                    }
                    // v0.3.10 · PC v0.10.8 (클로드 #851 규격 가) — 응답의 `mode`(screen)·`generation` 을 옵셔널로 읽는다.
                    let switchGeneration = DuckCastSession.intValue(screen["generation"])
                    await MainActor.run { [weak self] in
                        guard let self = self else { return }
                        if let gen = switchGeneration { self.screenSwitchGeneration = gen }
                        self.closeMediaForScreenSwitch()
                        self.pollState()
                        self.pollStateBurst()
                    }
                    // v0.3.10 — PC 의 링크→화면 전환은 PC 앱 화면 스레드가 처리하므로 잠깐 늦다(비동기).
                    // 그사이 `/windows` 를 부르면 PC 가 아직 '영상 재생 중'으로 보고 거절해 전체 화면 복귀가 먹통이 됐다.
                    // PC 가 실제로 화면 모드가 될 때까지 기다렸다가 전체 화면·창을 바꾼다.
                    await waitUntilScreenMode(connection: connection, token: token)
                    if how == "full" {
                        // 영상 재생 중 [PC 전체 화면] — 제어가 꺼져 있으면 /windows 없이 바로 PC 화면으로 복귀한다.
                        // 제어가 켜져 있을 때만 /windows d=full 로 전체 화면 범위를 맞춘다.
                        if controlOn {
                            let json = try await DuckCastAPI.post(connection: connection, path: "/windows",
                                                                  form: ["d": "full"], token: token)
                            DispatchQueue.main.async { [weak self] in
                                self?.handleWindowResult(json, switchingFromMedia: false)
                            }
                        } else {
                            DispatchQueue.main.async { [weak self] in
                                self?.showNotice("PC 화면으로 돌아왔어요")
                            }
                        }
                        return
                    }
                    if !controlOn {
                        DispatchQueue.main.async { [weak self] in
                            guard let self = self else { return }
                            self.showNotice(self.controlHint())
                        }
                        return
                    }
                }
                var form = ["d": how]
                if !ids.isEmpty {
                    form["w"] = ids.joined(separator: ",")
                    if ids.count > 1, let sound = soundID, ids.contains(sound) {
                        form["sound"] = sound
                    }
                } else if !id.isEmpty {
                    form["w"] = id
                }
                let json = try await DuckCastAPI.post(connection: connection, path: "/windows",
                                                      form: form, token: token)
                DispatchQueue.main.async { [weak self] in
                    self?.handleWindowResult(json, switchingFromMedia: switchingFromMedia)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    /// v0.3.10 — 링크 재생을 멈춘 뒤 PC 가 실제로 `screen` 모드가 될 때까지(최대 약 5초) `/state` 를 지켜본다.
    /// 화면 모드가 되면 바로 상태를 반영해 PC 화면 소켓을 다시 이어 준다.
    private func waitUntilScreenMode(connection: DuckConnection, token: String?) async {
        for _ in 0..<26 {
            if Task.isCancelled { return }
            let query = await MainActor.run { [weak self] in self?.currentStateQuery() ?? DuckCastAPI.StateQuery() }
            if let state = try? await DuckCastAPI.fetchState(connection: connection, token: token, query: query),
               state.mode != "media" {
                await MainActor.run { [weak self] in
                    guard let self = self, self.connection?.id == connection.id, !self.intentionalDisconnect else { return }
                    self.applyState(state)
                }
                return
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        // 시간 안에 화면 모드로 못 넘어갔다 — 낡은 상태 무시 표시를 풀어 둔다(다음 /state 는 그대로 반영).
        await MainActor.run { [weak self] in self?.screenSwitchGeneration = nil }
    }

    /// JSON 숫자(Int·NSNumber·문자열)를 Int 로 — `/view-link` 응답의 `generation` 같은 옵셔널 값 읽기.
    static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let value = any as? Int { return value }
        if let text = any as? String { return Int(text) }
        return nil
    }

    private func handleWindowResult(_ json: [String: Any], switchingFromMedia: Bool) {
        if json["ok"] as? Bool ?? false {
            if switchingFromMedia { closeMediaForScreenSwitch() }
            if let text = json["text"] as? String, !text.isEmpty {
                showNotice(text)
            }
            pollState()
            pollStateBurst()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.refreshWindows()
            }
        } else {
            showNotice(json["error"] as? String ?? "바꾸지 못했어요.")
        }
    }

    /// v0.3.4 — 대기모드(PC 가 창을 PC 로 돌려보낸 쉬는 상태로).
    /// 영상 재생 중이면 먼저 PIN 만으로 영상을 멈추고 PC 화면으로 돌아간다.
    /// PC v0.10.3 은 보내던 창이 있어야 대기모드로 가므로, PC 전체 화면이면(보내는 창 없음)
    /// 첫 창을 잠깐 고른 뒤 바로 돌려보내 대기모드로 만든다.
    func goResting() {
        guard !uiLocked, let connection = connection else { return }
        let token = self.token
        let wasMedia = pcState.mode == "media"
        let controlOn = controlEnabled
        Task { [weak self] in
            do {
                if wasMedia {
                    let screen = try await DuckCastAPI.post(connection: connection, path: "/view-link",
                                                            form: ["d": "screen"], token: token)
                    if !(screen["ok"] as? Bool ?? false) {
                        let message = screen["error"] as? String ?? "영상 재생을 멈추지 못했어요."
                        DispatchQueue.main.async { [weak self] in self?.showNotice(message) }
                        return
                    }
                    let switchGeneration = DuckCastSession.intValue(screen["generation"])
                    await MainActor.run { [weak self] in
                        guard let self = self else { return }
                        if let gen = switchGeneration { self.screenSwitchGeneration = gen }
                        self.closeMediaForScreenSwitch()
                        self.pollState()
                        self.pollStateBurst()
                    }
                    // v0.3.10 — PC 가 실제로 화면 모드가 될 때까지 기다린다(구버전 PC 는 전환이 비동기).
                    await waitUntilScreenMode(connection: connection, token: token)
                }
                if !controlOn {
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        self.showNotice(self.controlHint())
                    }
                    return
                }
                let list = try await DuckCastAPI.post(connection: connection, path: "/windows",
                                                      form: ["d": "list"], token: token)
                if list["ok"] as? Bool ?? false {
                    if list["resting"] as? Bool ?? false {
                        DispatchQueue.main.async { [weak self] in self?.showNotice("이미 대기 모드예요") }
                        return
                    }
                    if list["sending"] as? Bool ?? true {
                        let back = try await DuckCastAPI.post(connection: connection, path: "/windows",
                                                              form: ["d": "back"], token: token)
                        DispatchQueue.main.async { [weak self] in
                            self?.handleWindowResult(back, switchingFromMedia: false)
                        }
                        return
                    }
                    let rows = PCWindow.list(from: list)
                    guard let pick = rows.first(where: { !$0.small }) ?? rows.first else {
                        DispatchQueue.main.async { [weak self] in self?.showNotice("대기 모드로 돌려보낼 창이 없어요.") }
                        return
                    }
                    let chosen = try await DuckCastAPI.post(connection: connection, path: "/windows",
                                                            form: ["d": "pick", "w": pick.id], token: token)
                    guard chosen["ok"] as? Bool ?? false else {
                        let message = chosen["error"] as? String ?? "대기 모드로 전환하지 못했어요."
                        DispatchQueue.main.async { [weak self] in self?.showNotice(message) }
                        return
                    }
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    let back = try await DuckCastAPI.post(connection: connection, path: "/windows",
                                                          form: ["d": "back"], token: token)
                    DispatchQueue.main.async { [weak self] in
                        self?.handleWindowResult(back, switchingFromMedia: false)
                    }
                } else {
                    let message = list["error"] as? String ?? "대기 모드로 전환하지 못했어요."
                    DispatchQueue.main.async { [weak self] in self?.showNotice(message) }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    // MARK: - v0.3.4 (#787) — 앱을 다시 켤 때 밖 주소로 자동 연결

    /// 키체인에 유효한 밖 주소 세션이 있으면 바로 연결한다(만료됐으면 바로 지운다).
    /// v0.3.6 (#803) — 마지막 연결이 밖이었을 때만 저절로 붙는다.
    /// 집 안 PC 에 연결한 뒤에는 남아 있는 밖 세션([밖 연결 이어 하기])으로 먼저 붙지 않는다.
    func restoreOutsideIfNeeded() {
        guard connection == nil, status == .idle else { return }
        guard UserDefaults.standard.bool(forKey: DuckCastSession.lastConnectionOutsideKey) else { return }
        guard let saved = OutsideSessionStore.load() else { return }
        if saved.remaining <= 5 {
            OutsideSessionStore.clear()
            return
        }
        connect(saved.connection)
    }

    /// 영상 재생 중 전체 화면·창으로 바꿀 때 — 플레이어를 완전히 닫고, 이 HLS 가 다시 열리지 않게 막는다.
    /// v0.3.10 — AVPlayer·아이템·관찰자·AirPlay 경로까지 `hardReset()` 으로 앱을 껐다 켠 것과 같게 정리한다.
    /// (AVPlayer·AirPlay 상태가 남아 PC 화면 복귀가 먹통이 되고 새로고침으로도 안 풀리던 문제)
    private func closeMediaForScreenSwitch() {
        if !pcState.vodHLS.isEmpty {
            hlsSuppressedURL = pcState.vodHLS
            lastOpenedHLSURL = pcState.vodHLS
        }
        mediaPlayer.hardReset()
        pendingSeekTarget = nil
        if !currentPlayURL.isEmpty { currentPlayURL = "" }
    }

    // MARK: - 회전

    func rotateScreen(_ degrees: Int) {
        guard !uiLocked, let connection = connection else { return }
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
        if error is CancellationError { return "" }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cannotConnectToHost:
                return "PC에 연결하지 못했어요. 같은 와이파이인지, PC에서 '송출 시작'을 눌렀는지 확인해 주세요."
            case .timedOut:
                // v0.3.8 — 시스템 문구("요청 시간이 초과되었습니다.") 대신 까닭과 할 일을 적어 준다.
                return "PC의 응답이 없어요(시간 초과). PC 덕캐스트가 켜져 있는지, 같은 와이파이인지 확인한 뒤 다시 시도해 주세요."
            case .notConnectedToInternet, .networkConnectionLost:
                return "와이파이가 끊겼어요. 같은 와이파이에 연결돼 있는지 확인해 주세요."
            case .cancelled:
                // v0.3.8 — 새로고침·재연결로 버린 요청은 안내를 띄우지 않는다(빈 글자는 showNotice 가 무시).
                return ""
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
            self.cancelConnectTimeout()
            // v0.3.7 빌드 13 · 클로드 #827 — 다시 붙었으니 2초 지연 화면 지우기를 취소한다.
            self.cancelDelayedClearDisplay()
            // v0.3.8 — 다시 붙었으니 조각 감시 시계를 새로 세고, 5초 유예를 준다.
            self.touchFrameClock()
            self.frameStallCount = 0
            self.consecutiveStateTimeouts = 0
            self.statsSendInFlight = false
            self.status = .connected
            // v0.3.8 · 클로드 #837-4 — 재연결 중에 화면 꺼짐 막기가 풀렸어도 이어지면 다시 막는다.
            UIApplication.shared.isIdleTimerDisabled = true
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
