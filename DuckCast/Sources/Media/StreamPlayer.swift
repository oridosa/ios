import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import QuartzCore
import UIKit

/// v0.3.4 · PC v0.10.3 — 보는 기기가 고르는 두 가지 영상 모드.
///
/// - 부드러운(smooth, 기본): PC 가 조각을 버리지 않고 4초까지 쌓아 준다. 앱은 0.5초쯤 모아 두고
///   시계 배율을 바꾸지 않는다(소리 렌더러가 버퍼를 비우지 않게). 조작 반응은 0.5초쯤 늦다.
/// - 즉각(instant): PC 가 밀리면 옛 조각을 버리고 다음 키프레임부터 준다.
///   v0.3.6 (#807) — 목표를 그림 간격(fps) + 20ms(적어도 30ms)로 줄이고, 한도는 목표 + 50ms,
///   최대 앞섬은 80ms 로 낮춰 밀리면 바로 최신 프레임으로 건너뛴다. 부드러운 모드 값은 그대로 둔다.
///   v0.3.11 — **소리 없이 영상만**(무음 저지연): 오디오 렌더러를 시계에서 떼고 오디오 조각을 아예 만들지 않는다.
///   목표·한도·건너뛰기 기준을 더 조여 60fps 약 25ms · 30fps 약 41ms 로 당겼다(집 안 LAN).
///   v0.3.11 빌드 18 · 클로드 #859 (규격 나) — 즉각 모드이고 초기화 조각에 소리 트랙이 없으면(`hasAudio == false`)
///   `displayLayer` 를 시계에서 떼어(무버퍼 직행) 도착한 모든 그림에 `DisplayImmediately` 를 달아 받는 즉시 띄운다.
///   이때 버퍼 목표·멈춤·건너뛰기·밖 여유 계산은 쉬고, 부드러운 모드로 바뀌거나 소리 트랙이 생기면 시계에 다시 붙인다.
enum StreamMode: String, CaseIterable, Identifiable {
    case smooth
    case instant

    var id: String { rawValue }

    var label: String {
        self == .smooth ? "부드러운 영상 모드" : "즉각 모드"
    }

    var shortLabel: String {
        self == .smooth ? "부드러운" : "즉각"
    }

    // 부드러운 모드(기본) — 합격한 값이므로 v0.3.6 에서도 절대 바꾸지 않는다.
    /// 버퍼 목표(µs).
    static let smoothTargetUS: Int64 = 500_000
    /// 버퍼가 말라 오른 목표의 한도(µs).
    static let smoothMaxTargetUS: Int64 = 1_200_000
    /// 목표보다 이만큼 밀리면 최신 쪽으로 건너뛴다(µs).
    static let smoothMaxLeadUS: Int64 = 2_000_000

    // 즉각 모드 — PC 송출 fps(`/state.screen.fps`)로 그림 간격을 계산한다(모르면 60fps).
    /// v0.3.11 — 즉각 모드는 소리를 빼고(무음 저지연) 그림 간격 + 8ms(적어도 15ms)만 모은다.
    /// 60fps 약 25ms · 30fps 약 41ms · 15fps 약 75ms. (v0.3.10: 그림 간격 + 20ms → 60fps 37ms)
    static func instantTargetUS(fps: Int) -> Int64 {
        let clamped = max(1, min(120, fps))
        return max(15_000, 1_000_000 / Int64(clamped) + 8_000)
    }

    /// 즉각 모드 한도(µs): 목표 + 30ms. (v0.3.10: +50ms)
    static func instantMaxTargetUS(fps: Int) -> Int64 {
        instantTargetUS(fps: fps) + 30_000
    }

    /// 즉각 모드 최대 앞섬(µs): 40ms — 넘으면 바로 최신 쪽으로 건너뛴다. (v0.3.10: 80ms)
    static let instantMaxLeadUS: Int64 = 40_000

    // v0.3.9 — 즉각 모드 `rate_changes` 폭주 방지(실기 diag.json: 2분에 1,229회, buffer 36ms / target 37ms).
    // v0.3.11 — 소리를 뺐으니 배율 변경이 가볍다. 최소 안전선만 남기고 촘촘하게 줄였다.
    /// 다시 출발할 때 목표에 더해 두는 여유(µs) — 2초 안에 두 번째 멈춤이 왔을 때만. (v0.3.10: 40ms)
    static let instantResumeMarginUS: Int64 = 25_000
    /// 출발한 뒤 이만큼(0.4초)은 버퍼가 얇아져도 시계를 세우지 않는다(정말 바닥났을 때만 세운다). (v0.3.10: 0.9초)
    static let instantMinPlayUS: Int64 = 400_000
    /// 최신 쪽으로 건너뛰기(시계 옮기기)의 데드밴드(µs) — 목표+최대앞섬+15ms 를 넘을 때만. (v0.3.10: 30ms)
    static let instantSkipBandUS: Int64 = 15_000
    /// 건너뛰기는 마지막 배율 변경 뒤 이만큼(0.25초) 지나야 한다. (v0.3.10: 0.5초)
    static let instantSkipCooldown: TimeInterval = 0.25

    // v0.3.9 · 클로드 #842 — 밖(터널) 연결일 때 즉각 모드 여유(집 안 LAN 저지연 값은 그대로).
    /// 밖에서 목표 버퍼에 더하는 값(µs): 60fps 37→117ms.
    static let instantOutsideTargetBonusUS: Int64 = 80_000
    /// 밖에서 최대 앞섬(건너뛰기)·데드밴드에 더하는 값(µs): 80→200ms.
    static let instantOutsideLeadBonusUS: Int64 = 120_000
    /// 밖에서 다시 출발할 때 목표에 더하는 여유(µs): 목표+100ms.
    static let instantOutsideResumeMarginUS: Int64 = 100_000
}

/// `{"t":"st", …}` 로 PC 에 보내는 재생 숫자(#776).
struct StreamStats {
    let bufferMS: Int
    let targetMS: Int
    let stalls: Int
    let flushes: Int
    let rateChanges: Int
}

/// DuckCast H.264(fMP4) WebSocket 스트림을 iOS 네이티브 디코더로 재생한다.
///
/// - 영상: `AVSampleBufferDisplayLayer` — 동기화 시계(`AVSampleBufferRenderSynchronizer`)에 물려
///   각 프레임의 PTS에 맞춰 부드럽게 표시한다(DisplayImmediately로 건너뛰지 않는다).
/// - 소리: `AVSampleBufferAudioRenderer` — 같은 시계에 물려 영상과 함께 재생한다.
/// - v0.3.4 — 소리 끊김의 원인이던 시계 배율 변경(1.0↔0.97↔1.03)을 없앴다.
///   `AVSampleBufferAudioRenderer` 는 배율을 바꿀 때마다 담아 둔 소리를 비우기 때문이다
///   (`AVSampleBufferAudioRendererWasFlushedAutomatically`). 이제 배율은 처음 시작·멈춤·건너뛰기 때만 바꾸고,
///   최근 1초 남짓한 소리 조각을 들고 있다가 자동으로 비워지면 지금 시계 이후부터 다시 채운다.
/// - 모드별 목표 버퍼: 부드러운 500ms(안 마르면 1.2s 까지 늘림) · 즉각은 그림 간격+20ms(최대 목표+50ms, 최대 앞섬 80ms).
///   버퍼가 lowWater(8ms) 아래로 떨어지면 시계를 세우고(멈춤 +1), 목표만큼 차면 다시 출발한다.
final class StreamPlayer {
    let displayLayer = AVSampleBufferDisplayLayer()

    // MARK: - v0.3.12 빌드 22 — 외부 TV 전용 두 번째 표시 레이어
    /// TV(외부 디스플레이)로 아이패드 화면과 **같은 그림**을 함께 보내는 보조 레이어.
    /// `둘 다` 모드일 때 `ExternalDisplayManager` 가 TV 창에 붙이고 `setExternalSink(true)` 를 부른다.
    /// (`TV만` 모드는 예전처럼 `displayLayer` 하나를 TV 창으로 옮기므로 이 레이어를 쓰지 않는다.)
    let externalDisplayLayer = AVSampleBufferDisplayLayer()
    /// TV 창이 붙어 있는 동안 true — `displayLayer` 로 보낸 그림의 복사본을 TV 레이어에도 보낸다(renderQueue 위 값).
    private var externalSinkEnabled = false
    /// TV 레이어가 지금 `synchronizer` 시계에 올라가 있는지(즉각+무소리 무버퍼 직행이면 내려 둔다).
    private var externalOnClock = false
    private var externalPolling = false
    private var externalQueue: [CMSampleBuffer] = []
    /// TV 레이어는 스트림 중간에 붙을 수 있어 첫 키프레임부터 받는다.
    private var externalWaitingForKeyframe = true
    /// TV 레이어가 오래 막히면 이만큼(60fps 3초)에서 큐를 비우고 다음 키프레임부터 다시 잡는다.
    private let maxExternalQueueCount = 180

    private let audioRenderer = AVSampleBufferAudioRenderer()
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    /// v0.3.11 — 지금 소리 렌더러가 시계에 붙어 있는지(즉각 모드에서는 떼어 낸다).
    private var audioAttached = true
    /// v0.3.11 빌드 18 · 클로드 #859 (규격 나) — 지금 `displayLayer` 를 시계에서 떼어 무버퍼 직행 표시 중인지.
    private var displayDetached = false
    private let renderQueue = DispatchQueue(label: "duckcast.render", qos: .userInteractive)
    private let parser = FragmentedMP4Parser()

    private enum PlaybackState {
        case idle      // 초기화 조각을 받고 버퍼가 목표만큼 찰 때까지 기다리는 중
        case playing   // 시계가 돌고 있음
        case buffering // 버퍼가 말라 시계를 세워 두고 다시 모으는 중
    }

    private var playbackState: PlaybackState = .idle
    private var videoQueue: [CMSampleBuffer] = []
    private var audioQueue: [CMSampleBuffer] = []
    private var videoPolling = false
    private var audioPolling = false
    private var waitingForKeyframe = true
    private var originUS: Int64?
    private var firstPTSUS: Int64?
    private var maxEndUS: Int64 = 0

    /// v0.3.4 — 보기 모드(부드러운·즉각). 처음은 부드러운 영상 모드다.
    private var mode: StreamMode = .smooth
    /// v0.3.6 (#807) — PC 송출 fps(`/state.screen.fps`). 즉각 모드 목표(그림 간격 + 20ms)를 정한다. 모르면 60.
    private var sourceFPS: Int = 60
    /// v0.3.9 · 클로드 #842 — 밖(외부 터널) 연결인지. 터널은 흔들림이 커서 즉각 모드도 여유를 넉넉히 둔다(집 안 LAN 은 그대로).
    private var isOutside = false
    /// 밖일 때 즉각 모드 목표에 더하는 여유(60fps 37→117ms).
    private var instantOutsideExtraUS: Int64 { isOutside ? StreamMode.instantOutsideTargetBonusUS : 0 }
    private var targetFloorUS: Int64 {
        mode == .smooth ? StreamMode.smoothTargetUS
            : StreamMode.instantTargetUS(fps: sourceFPS) + instantOutsideExtraUS
    }
    private var targetCeilUS: Int64 {
        mode == .smooth ? StreamMode.smoothMaxTargetUS
            : StreamMode.instantMaxTargetUS(fps: sourceFPS) + instantOutsideExtraUS
    }
    private var maxLeadUS: Int64 {
        mode == .smooth ? StreamMode.smoothMaxLeadUS
            : StreamMode.instantMaxLeadUS + (isOutside ? StreamMode.instantOutsideLeadBonusUS : 0)
    }
    /// 버퍼가 바닥나 멈춘 뒤 다시 출발할 때 목표에 더해 두는 여유.
    /// v0.3.10 · 클로드 #846-4 — 집 안 LAN 즉각 모드는 **첫 멈춤에는 여유를 더하지 않는다**(빠른 반응 유지).
    /// 2초 안에 두 번째 멈춤이 왔을 때만 +40ms. 밖(터널)은 예전처럼 늘 +100ms.
    private func resumeMarginUS(at now: TimeInterval) -> Int64 {
        guard mode == .instant else { return 0 }
        if isOutside { return StreamMode.instantOutsideResumeMarginUS }
        let recent = underrunTimes.filter { now - $0 <= 2.0 }.count
        return recent >= 2 ? StreamMode.instantResumeMarginUS : 0
    }
    /// 최신 쪽으로 건너뛰기 데드밴드. 밖은 더 크게.
    private var skipBandUS: Int64 {
        guard mode == .instant else { return 0 }
        return StreamMode.instantSkipBandUS + (isOutside ? StreamMode.instantOutsideLeadBonusUS : 0)
    }

    // MARK: - v0.3.10 — 장시간 시청 버벅임 사전 방지(큐 상한 · 뒤처진 프레임 버리기 · 시계 재동기화)
    /// 영상 큐 상한(60fps 4초) — 넘으면 가장 최근 키프레임 앞의 오래된 프레임은 버리고 시계를 최신 쪽으로 옮긴다.
    private let maxVideoQueueCount = 240
    /// 소리 큐 상한(AAC 48kHz 약 8.5초) — 넘으면 오래된 절반을 버린다.
    private let maxAudioQueueCount = 400
    /// 최근 2초 안에 버퍼가 말라 멈춘 시각들(즉각 모드 재출발 여유 판단).
    private var underrunTimes: [TimeInterval] = []
    /// v0.3.10 — 디코더 복구가 잇달아 일어나면 소켓을 새로 열어 키프레임부터 깨끗이 받는다(DuckCastSession 이 소켓을 다시 연다).
    var onNeedsReopen: (() -> Void)?
    private var recoverCount = 0
    private var lastRecoverAt: TimeInterval = 0
    private var reopenRequested = false
    /// v0.3.10 · 클로드 #851-1 — 부드러운 모드에서 목표보다 0.5초 넘게 앞선 채로 있기 시작한 시각.
    /// 10초가 지나면 한 번 건너뛰어 누적 지연을 되돌린다.
    private var smoothOverSince: TimeInterval?

    /// 버퍼가 마른 뒤 목표를 다시 내리는 한 걸음과, 안 마른 채 지나야 하는 조용한 시간.
    private let recoverStepUS: Int64 = 25_000
    private let recoverSeconds: TimeInterval = 180.0
    /// 버퍼가 마른 뒤 목표를 올리는 한 걸음(최대 `maxTargetUS` 까지).
    private let targetStepUS: Int64 = 50_000
    /// 시계를 세우는 바닥선 — 8ms 까지 참는다.
    private let lowWaterUS: Int64 = 8_000

    /// 감상 목표(버퍼가 말라 올라갔다가 3분씩 조용하면 25ms 씩 내려온다).
    private var steadyTargetUS: Int64 = StreamMode.smoothTargetUS
    /// 화면에 쓰는 목표.
    private var currentTargetUS: Int64 = StreamMode.smoothTargetUS
    private var currentRate: Float = 1.0
    /// v0.3.3 — 우리가 시계 배율을 바꾼 시각. 시스템 자동 flush 가 이 때문인지 가른다.
    private var lastRateChangeAt: TimeInterval = 0
    /// v0.3.9 — 마지막으로 `playing`(배율 1.0)으로 출발한 시각. 즉각 모드의 최소 재생 시간(히스테리시스)에 쓴다.
    private var lastStartAt: TimeInterval = 0
    private var lastUnderrunAt: TimeInterval = CACurrentMediaTime()
    /// 지금 시계와 버퍼 끝 사이(초). PC 자동 화질·통계에 ahead 로 보낸다.
    private var aheadUS: Int64 = 0

    // MARK: - v0.3.8 — 잠금 없는 통계 스냅샷(클로드 #837-3)
    /// v0.3.7 까지 `snapshotStats()` 가 메인 스레드에서 `renderQueue.sync` 를 불렀다.
    /// 디코더·렌더 큐가 막히면 앱 화면 전체가 같이 멈출 수 있어서, renderQueue 가 25ms 마다
    /// 갱신해 둔 값만 `NSLock` 으로 잎어 쓴다(메인에서 renderQueue 를 기다리지 않는다).
    private let statsLock = NSLock()
    private var publishedStats = StreamStats(bufferMS: 0, targetMS: 0, stalls: 0, flushes: 0, rateChanges: 0)
    private var publishedAheadUS: Int64 = 0

    /// 버퍼가 마를 때마다 +1 (연결 뒤 누적). 연결 정보 카드의 '멈춤 N회'.
    private(set) var underrunCount: Int = 0
    /// 지금 목표 버퍼(ms). 연결 정보 카드의 '목표 Mms'.
    private(set) var currentTargetMS: Int = 0
    /// v0.3.4 — 시스템이 소리 렌더러를 자동으로 비운 횟수와 시계 배율을 바꾼 횟수(진단 `{"t":"st"}`).
    private var flushCount: Int = 0
    private var rateChangeCount: Int = 0
    /// v0.3.4 — 최근 1초 남짓한 소리 조각. 렌더러가 비워지면 지금 시계 이후부터 다시 넣는다.
    private var recentAudio: [CMSampleBuffer] = []
    private let recentAudioWindowUS: Int64 = 1_200_000
    /// (멈춤 횟수, 목표 ms) 가 바뀔 때마다 메인 스레드로 알려 준다.
    var onBufferStats: ((Int, Int) -> Void)?
    private var publishedUnderruns = -1
    private var publishedTargetMS = -1

    var aheadSeconds: Double {
        statsLock.lock()
        defer { statsLock.unlock() }
        return max(0, Double(publishedAheadUS) / 1_000_000.0)
    }

    private var checkTimer: DispatchSourceTimer?
    /// v0.3.3 — 시스템이 소리 렌더러를 자동으로 비우는 알림(AVSampleBufferAudioRendererWasFlushedAutomatically).
    private var audioFlushedObserver: NSObjectProtocol?
    /// 사용자가 켠 음소거와, PC 영상 재생 중 자동으로 거는 음소거를 따로 둔다.
    private var userMuted = false
    private var mediaMuted = false

    private(set) var hasAudioTrack = false

    /// v0.3.11 빌드 18 · 클로드 #859 (규격 나) — 즉각 모드이고 초기화 조각에 소리 트랙이 없으면(hasAudio == false)
    /// 시계·버퍼 없이 받는 즉시 띄우는 무버퍼 직행 표시를 한다.
    private var isDirectDisplay: Bool { mode == .instant && !hasAudioTrack }

    /// v0.3.7 — 옛 정지 그림을 지우려고 레이어를 숨긴 상태인지(다음 새 그림이 들어오면 다시 보인다).
    private var frameHidden = false

    var onVideoSize: ((CGSize) -> Void)?
    var onAudioChange: ((Bool) -> Void)?
    var onEvent: ((String) -> Void)?

    init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        // v0.3.12 빌드 22 — TV 전용 보조 레이어. TV 창이 붙을 때(둘 다 모드)만 시계에 올라간다.
        externalDisplayLayer.videoGravity = .resizeAspect
        externalDisplayLayer.backgroundColor = UIColor.black.cgColor
        // 영상과 소리를 하나의 시계에 함께 등록한다. 소리가 없는 스트림에서도 displayLayer가 이 시계를 따른다.
        synchronizer.addRenderer(displayLayer)
        synchronizer.addRenderer(audioRenderer)
        // 지터 버퍼가 찬 뒤 `setRate(1.0, time:)`으로 직접 출발하므로, 미디어가 적다고 시작을 미루지 않게 한다.
        synchronizer.delaysRateChangeUntilHasSufficientMediaData = false
        startCheckTimer()
        // v0.3.3 — 장시간 시청 중 시스템이 소리 렌더러를 비워 버리면(전화·출력 경로 변경 등) 다시 채운다.
        let flushedName = Notification.Name("AVSampleBufferAudioRendererWasFlushedAutomaticallyNotification")
        audioFlushedObserver = NotificationCenter.default.addObserver(
            forName: flushedName, object: audioRenderer, queue: nil) { [weak self] _ in
            guard let self = self else { return }
            self.renderQueue.async { [weak self] in self?.handleAudioFlushed() }
        }
    }

    deinit {
        checkTimer?.cancel()
        if let observer = audioFlushedObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - 밖으로 여는 조작

    func setVideoGravity(mode: VideoFitMode) {
        DispatchQueue.main.async { [weak self] in
            self?.displayLayer.videoGravity = mode.gravity
        }
    }

    // MARK: - v0.3.12 빌드 22 — TV 전용 두 번째 레이어 켜고 끄기

    /// TV(외부 디스플레이) 창이 붙는 동안 이 레이어로도 같은 그림을 보낸다. 끄면 시계에서 떼고 비운다.
    func setExternalSink(_ enabled: Bool) {
        renderQueue.async { [weak self] in
            guard let self = self, self.externalSinkEnabled != enabled else { return }
            self.externalSinkEnabled = enabled
            self.stopExternalAndFlushLocked()
            self.syncExternalClockLocked()
        }
    }

    /// renderQueue 위 — 외부 TV 레이어의 받기·큐를 비우고 다음 키프레임부터 다시 받게 한다.
    private func stopExternalAndFlushLocked() {
        if externalPolling {
            externalPolling = false
            externalDisplayLayer.stopRequestingMediaData()
        }
        externalQueue.removeAll()
        externalDisplayLayer.flush()
        externalWaitingForKeyframe = true
    }

    /// renderQueue 위 — TV 레이어를 아이패드 레이어와 같은 시계(또는 무버퍼 직행)에 맞춘다.
    private func syncExternalClockLocked() {
        let wantOnClock = externalSinkEnabled && !displayDetached
        guard wantOnClock != externalOnClock else { return }
        if wantOnClock {
            synchronizer.addRenderer(externalDisplayLayer)
            externalOnClock = true
        } else {
            synchronizer.removeRenderer(externalDisplayLayer, at: .invalid, completionHandler: nil)
            externalOnClock = false
        }
    }

    /// v0.3.4 — 부드러운/즉각 모드. 목표 버퍼를 바꾸고 다음 조각부터 그 목표로 모은다.
    /// v0.3.11 — 즉각 모드는 소리 렌더러를 시계에서 떼고(무음 저지연) 확인 주기도 8ms 로 좁힌다.
    func setMode(_ newMode: StreamMode) {
        renderQueue.async { [weak self] in
            guard let self = self, self.mode != newMode else { return }
            self.mode = newMode
            // v0.3.11 빌드 18 · 규격 나 — 모드에 맞춰 displayLayer 를 시계에서 떼거나(즉각+무소리) 다시 붙인다.
            self.syncDisplayAttachmentLocked()
            if newMode == .instant {
                // 즉각 모드로 바꾸면 부드러운 모드에서 오른 목표를 버리고 바로 최저 목표에서 시작한다.
                // 소리는 아예 렌더링하지 않는다(오디오 디코딩·버퍼·시계 동기화 전부 스킵).
                self.detachAudioLocked()
                self.steadyTargetUS = self.targetFloorUS
                self.currentTargetUS = self.targetFloorUS
            } else {
                self.attachAudioLocked()
                self.steadyTargetUS = min(self.targetCeilUS, max(self.targetFloorUS, self.steadyTargetUS))
                self.currentTargetUS = min(self.targetCeilUS, max(self.targetFloorUS, self.currentTargetUS))
            }
            self.lastUnderrunAt = CACurrentMediaTime()
            self.scheduleCheckTimer()
        }
    }

    /// v0.3.11 — 즉각 모드: 소리 렌더러를 시계에서 떼고 쌓여 있던 소리를 모두 버린다(무음 저지연).
    private func detachAudioLocked() {
        if audioPolling {
            audioPolling = false
            audioRenderer.stopRequestingMediaData()
        }
        audioQueue.removeAll()
        recentAudio.removeAll()
        audioRenderer.flush()
        if audioAttached {
            // v0.3.11 — `.invalid` = 바로 뗀다(다음 소리까지 기다리지 않는다).
            synchronizer.removeRenderer(audioRenderer, at: .invalid, completionHandler: nil)
            audioAttached = false
        }
    }

    /// v0.3.11 빌드 18 · 클로드 #859 (규격 나) — 모드와 소리 트랙 유무에 맞춰 `displayLayer` 를 시계에 붙이거나 뗀다.
    /// - 즉각 모드 + 소리 트랙 없음: 시계에서 즉시 분리(`removeRenderer(at: .invalid)`). 받은 그림은 `DisplayImmediately` 로 바로 표시.
    /// - 부드러운 모드이거나 소리 트랙이 생김: 다시 `synchronizer` 에 붙여 기존 시계·버퍼 재생으로 복귀(다음 키프레임부터).
    private func syncDisplayAttachmentLocked() {
        let wantDetached = isDirectDisplay
        guard wantDetached != displayDetached else { return }
        if videoPolling {
            videoPolling = false
            displayLayer.stopRequestingMediaData()
        }
        videoQueue.removeAll()
        displayLayer.flush()
        if wantDetached {
            synchronizer.removeRenderer(displayLayer, at: .invalid, completionHandler: nil)
            displayDetached = true
        } else {
            synchronizer.addRenderer(displayLayer)
            displayDetached = false
        }
        // v0.3.12 빌드 22 — TV 레이어도 아이패드 레이어와 같은 시계/무버퍼 상태를 따른다.
        syncExternalClockLocked()
        playbackState = .idle
        waitingForKeyframe = true
        firstPTSUS = nil
        maxEndUS = 0
        aheadUS = 0
        currentRate = 0.0
        underrunTimes.removeAll()
        smoothOverSince = nil
        if !displayDetached {
            changeRate(0.0, time: .zero)
        }
        scheduleCheckTimer()
    }

    /// 부드러운 모드: 소리 렌더러를 다시 시계에 붙인다(소리·품질은 예전 그대로).
    private func attachAudioLocked() {
        if !audioAttached {
            synchronizer.addRenderer(audioRenderer)
            audioAttached = true
        }
        audioRenderer.isMuted = userMuted || mediaMuted
    }

    /// v0.3.6 (#807) — PC 송출 fps(`/state.screen.fps`)에 맞춰 즉각 모드 목표를 다시 잡는다.
    func setSourceFPS(_ fps: Int) {
        guard fps > 0 else { return }
        renderQueue.async { [weak self] in
            guard let self = self else { return }
            let clamped = max(1, min(120, fps))
            guard self.sourceFPS != clamped else { return }
            self.sourceFPS = clamped
            if self.mode == .instant {
                let floor = self.targetFloorUS
                let ceil = self.targetCeilUS
                self.steadyTargetUS = min(ceil, max(floor, self.steadyTargetUS))
                self.currentTargetUS = min(ceil, max(floor, self.currentTargetUS))
            }
        }
    }

    /// v0.3.9 · 클로드 #842 — 밖(외부 터널) 연결이면 즉각 모드 목표·여유를 넉넉히 잡는다(집 안 LAN 은 기존 저지연 유지).
    func setOutside(_ outside: Bool) {
        renderQueue.async { [weak self] in
            guard let self = self, self.isOutside != outside else { return }
            self.isOutside = outside
            let floor = self.targetFloorUS
            let ceil = self.targetCeilUS
            if self.mode == .instant {
                self.steadyTargetUS = min(ceil, max(floor, self.steadyTargetUS))
                self.currentTargetUS = min(ceil, max(floor, self.currentTargetUS))
            } else {
                self.steadyTargetUS = min(ceil, max(floor, self.steadyTargetUS))
                self.currentTargetUS = self.steadyTargetUS
            }
        }
    }

    func setMuted(_ muted: Bool) {
        renderQueue.async { [weak self] in
            guard let self = self else { return }
            self.userMuted = muted
            self.audioRenderer.isMuted = self.userMuted || self.mediaMuted
        }
    }

    /// v0.3.3 — PC 가 영상 링크(media)를 재생하는 동안은 실시간 화면의 소리를 음소거해
    /// AVPlayer 소리와 겹치지 않게 한다.
    func setMediaMuted(_ muted: Bool) {
        renderQueue.async { [weak self] in
            guard let self = self else { return }
            self.mediaMuted = muted
            self.audioRenderer.isMuted = self.userMuted || self.mediaMuted
        }
    }

    func setVolume(_ volume: Float) {
        renderQueue.async { [weak self] in
            self?.audioRenderer.volume = max(0, min(1, volume))
        }
    }

    func reset() {
        renderQueue.async { [weak self] in
            self?.resetLocked()
        }
    }

    /// v0.3.7 — 끊김·재연결·새 연결 시 옛 정지 그림(마지막 화면)이 남지 않도록 버퍼·화면 레이어를 깔끔히 비운다.
    /// 다음 새 영상 조각이 들어올 때까지 검은 화면으로 둔다.
    func clearDisplay() {
        renderQueue.async { [weak self] in
            guard let self = self else { return }
            self.resetStreamState(keepTarget: true)
            self.hideDisplayLocked()
        }
    }

    /// renderQueue 위 — 화면 레이어를 숨긴다(메인 스레드에서 적용). TV 레이어도 함께 숨긴다.
    private func hideDisplayLocked() {
        guard !frameHidden else { return }
        frameHidden = true
        DispatchQueue.main.async { [weak self] in
            self?.displayLayer.isHidden = true
            self?.externalDisplayLayer.isHidden = true
        }
    }

    /// renderQueue 위 — 새 그림을 넣기 직전에 숨겨 뒀던 레이어를 다시 보인다.
    private func showDisplayIfNeededLocked() {
        guard frameHidden else { return }
        frameHidden = false
        DispatchQueue.main.async { [weak self] in
            self?.displayLayer.isHidden = false
            self?.externalDisplayLayer.isHidden = false
        }
    }

    /// v0.3.4 — 조작 감지. 이제 목표 버퍼·시계 배율을 바꾸지 않는다(소리 렌더러가 버퍼를 비우던 원인).
    func noteInteraction() {
        // 속도를 바꾸지 않으므로 할 일이 없다. 부르는 쪽은 그대로 둔다.
    }

    /// v0.3.4 — 진단·통계용 재생 숫자(`{"t":"st"}`).
    /// v0.3.8 — renderQueue 를 기다리지(`sync` 하지) 않고 잠금으로 복사해 둔 마지막 값을 바로 돌려준다.
    func snapshotStats() -> StreamStats {
        statsLock.lock()
        defer { statsLock.unlock() }
        return publishedStats
    }

    /// WebSocket 바이너리 메시지: [1바이트 종류][fMP4 조각]
    /// 0x01 = 초기화(ftyp+moov), 0x02 = 미디어(moof+mdat), 0x03 = 다시 붙기(초기화 다시 기다림)
    func ingest(_ message: Data) {
        guard let kind = message.first else { return }
        let body = Data(message.dropFirst())
        renderQueue.async { [weak self] in
            guard let self = self else { return }
            switch kind {
            case 0x01:
                self.handleInit(body)
            case 0x02:
                self.handleMedia(body)
            case 0x03:
                self.handleRestart()
            default:
                break
            }
        }
    }

    // MARK: - 조각 처리 (renderQueue 위)

    private func handleInit(_ data: Data) {
        let ok = parser.parseInit(data)
        let size = parser.videoSize
        let hasAudio = parser.hasAudio
        let audioChanged = hasAudio != hasAudioTrack
        // v0.3.11 빌드 18 · 규격 나 — 소리 트랙 유무를 먼저 반영해야 즉각 모드 무버퍼 직행 표시를 맞게 붙이고 뗀다.
        if audioChanged {
            hasAudioTrack = hasAudio
        }
        // 소켓 재연결·화질 변경에서도 그동안 다듬은 목표 버퍼(steadyTargetUS)를 유지한다.
        resetStreamState(keepTarget: true)
        recoverCount = 0
        reopenRequested = false
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if size.width > 0 && size.height > 0 {
                self.onVideoSize?(size)
            }
            if audioChanged {
                self.onAudioChange?(hasAudio)
            }
            if !ok {
                self.onEvent?("PC 화면 스트림 정보를 읽지 못했어요.")
            }
        }
    }

    private func handleRestart() {
        parser.reset()
        // v0.3.11 빌드 18 — 소리 트랙 없음(hasAudio == false)을 먼저 반영해야 즉각 모드에서 무버퍼 직행으로 바뀐다.
        let audioWas = hasAudioTrack
        hasAudioTrack = false
        resetStreamState(keepTarget: true)
        if audioWas {
            DispatchQueue.main.async { [weak self] in self?.onAudioChange?(false) }
        }
    }

    /// 스트림 상태·버퍼·시계를 모두 처음으로 되돌린다(renderQueue 위).
    /// `keepTarget` — 소켓이 새로 붙을 때(0x03·init)는 장시간 다듬은 목표 버퍼를 그대로 둔다.
    private func resetStreamState(keepTarget: Bool = false) {
        stopPollingLocked()
        // v0.3.11 빌드 18 · 규격 나 — 즉각+무소리면 시계에서 분리, 아니면 시계에 다시 붙인다.
        syncDisplayAttachmentLocked()
        playbackState = .idle
        waitingForKeyframe = true
        originUS = nil
        firstPTSUS = nil
        maxEndUS = 0
        aheadUS = 0
        if keepTarget {
            steadyTargetUS = min(targetCeilUS, max(targetFloorUS, steadyTargetUS))
            currentTargetUS = steadyTargetUS
        } else {
            steadyTargetUS = targetFloorUS
            currentTargetUS = targetFloorUS
        }
        currentRate = 0.0
        lastUnderrunAt = CACurrentMediaTime()
        videoQueue.removeAll()
        audioQueue.removeAll()
        recentAudio.removeAll()
        underrunTimes.removeAll()
        smoothOverSince = nil
        displayLayer.flush()
        if audioAttached { audioRenderer.flush() }
        // v0.3.12 빌드 22 — 연결·재연결·화면 지우기 때 TV 레이어도 비우고 다음 키프레임부터 받는다.
        if externalSinkEnabled { stopExternalAndFlushLocked() }
        changeRate(0.0, time: .zero)
    }

    private func resetLocked() {
        parser.reset()
        underrunCount = 0
        flushCount = 0
        rateChangeCount = 0
        // v0.3.11 빌드 18 — 새 연결은 소리 트랙 없는 상태에서 시작한다(resetStreamState 전에 반영해야 표시 방식이 맞다).
        let audioWas = hasAudioTrack
        hasAudioTrack = false
        resetStreamState()
        // v0.3.8 — 통계 스냅샷도 0으로 돌린다.
        statsLock.lock()
        publishedAheadUS = 0
        publishedStats = StreamStats(bufferMS: 0, targetMS: Int((currentTargetUS + 500) / 1000),
                                     stalls: 0, flushes: 0, rateChanges: 0)
        statsLock.unlock()
        // v0.3.7 — 새 연결을 시작할 때 옛 정지 그림을 지운다.
        hideDisplayLocked()
        if audioWas {
            DispatchQueue.main.async { [weak self] in self?.onAudioChange?(false) }
        }
    }

    private func handleMedia(_ data: Data) {
        let samples = parser.parseMedia(data)
        if samples.isEmpty { return }

        for sample in samples {
            if originUS == nil {
                originUS = sample.dtsUS
            }
            let origin = originUS ?? 0
            let dts = max(0, sample.dtsUS - origin)
            let pts = max(0, sample.ptsUS - origin)

            if sample.isVideo {
                if waitingForKeyframe {
                    if !sample.isKeyframe { continue }
                    waitingForKeyframe = false
                }
                if let buffer = makeSampleBuffer(sample: sample, ptsUS: pts, dtsUS: dts) {
                    if !sample.isKeyframe {
                        markNotSync(buffer)
                    }
                    videoQueue.append(buffer)
                    noteBuffered(ptsUS: pts, durationUS: sample.durationUS)
                }
            } else {
                // v0.3.11 — 즉각 모드는 소리를 아예 만들지 않는다(무음 저지연 — 디코딩·버퍼·시계 동기화 스킵).
                if mode == .instant { continue }
                // 첫 키프레임보다 먼저 온 소리는 버린다(영상·소리 시작 시각을 맞추기 위해).
                if waitingForKeyframe { continue }
                if let buffer = makeSampleBuffer(sample: sample, ptsUS: pts, dtsUS: dts) {
                    audioQueue.append(buffer)
                    noteBuffered(ptsUS: pts, durationUS: sample.durationUS)
                }
            }
        }

        if !videoQueue.isEmpty {
            pumpVideo()
        }
        if !audioQueue.isEmpty {
            pumpAudio()
        }
        // v0.3.10 — 오래 켜 둬도 큐·버퍼가 쌓여 점점 버벅이지 않게, 상한을 넘으면 오래된 프레임을 버리고 재동기화한다.
        trimBacklogsIfNeeded()
        checkPlayback()
    }

    /// v0.3.10 — 큐가 상한을 넘으면 뒤처진 옛 프레임·소리를 버리고 시계를 최신 쪽으로 맞춘다.
    private func trimBacklogsIfNeeded() {
        if videoQueue.count > maxVideoQueueCount {
            if let keyIndex = videoQueue.lastIndex(where: { isSyncSample($0) }), keyIndex > 0 {
                // 가장 최근 키프레임 앞은 버린다(그 사이 프레임은 참조가 끊겨 디코딩되지 않는다).
                let cutPTS = bufferStartUS(videoQueue[keyIndex])
                videoQueue.removeFirst(keyIndex)
                audioQueue.removeAll { bufferEndUS($0) < cutPTS }
                jumpClockToLive(cutPTS: cutPTS)
            } else if videoQueue.count > maxVideoQueueCount * 2 {
                // 키프레임이 아예 없으면 다음 키프레임부터 깨끗이 받는다.
                videoQueue.removeAll()
                audioQueue.removeAll()
                waitingForKeyframe = true
                displayLayer.flush()
            }
        }
        if audioQueue.count > maxAudioQueueCount {
            let keep = maxAudioQueueCount / 2
            audioQueue.removeFirst(audioQueue.count - keep)
        }
        if recentAudio.count > 220 {
            recentAudio.removeFirst(recentAudio.count - 220)
        }
    }

    /// 재생 중 시계가 뒤처졌으면 최신(방금 받은 끝 - 목표) 쪽으로 시계를 옮긴다.
    private func jumpClockToLive(cutPTS: Int64) {
        guard playbackState == .playing else { return }
        let now = CACurrentMediaTime()
        let newTime = max(cutPTS, maxEndUS - currentTargetUS)
        let clock = clockUS()
        if newTime > clock {
            changeRate(1.0, time: CMTime(value: newTime, timescale: 1_000_000))
            currentRate = 1.0
            lastStartAt = now
        }
    }

    /// 이 샘플 버퍼가 키프레임(동기 샘플)인지 — 첨부에 `NotSync` 가 없으면 동기다.
    private func isSyncSample(_ buffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false),
              CFArrayGetCount(attachments) > 0 else { return true }
        let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFDictionary.self)
        guard let value = CFDictionaryGetValue(dictionary,
                                               Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque()) else {
            return true
        }
        let notSync = unsafeBitCast(value, to: CFBoolean.self)
        return !CFBooleanGetValue(notSync)
    }

    private func bufferStartUS(_ buffer: CMSampleBuffer) -> Int64 {
        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
        guard pts.isFinite else { return 0 }
        return Int64((pts * 1_000_000).rounded())
    }

    private func noteBuffered(ptsUS: Int64, durationUS: Int64) {
        if firstPTSUS == nil {
            firstPTSUS = ptsUS
        }
        maxEndUS = max(maxEndUS, ptsUS + durationUS)
    }

    // MARK: - 지터 버퍼와 재생 시계

    private func startCheckTimer() {
        let timer = DispatchSource.makeTimerSource(queue: renderQueue)
        timer.setEventHandler { [weak self] in
            self?.checkPlayback()
        }
        timer.resume()
        checkTimer = timer
        scheduleCheckTimer()
    }

    /// v0.3.11 — 즉각 모드는 8ms 마다(복귀 반응 25ms→8ms), 부드러운 모드는 예전처럼 25ms 마다 확인한다.
    /// v0.3.11 빌드 18 — 무버퍼 직행 표시(시계를 안 씀) 중에는 25ms 로 느슨하게 돈다.
    private func scheduleCheckTimer() {
        guard let timer = checkTimer else { return }
        let fast = mode == .instant && !isDirectDisplay
        let ms = fast ? 8 : 25
        let leeway = fast ? 1 : 5
        timer.schedule(deadline: .now() + .milliseconds(ms),
                       repeating: .milliseconds(ms),
                       leeway: .milliseconds(leeway))
    }

    /// v0.3.4 — 시계 배율은 처음 출발·멈춤·건너뛰기 때만 바꾼다(평소에는 1.0 그대로).
    private func changeRate(_ rate: Float, time: CMTime) {
        // v0.3.11 빌드 18 · 규격 나 — displayLayer 를 시계에서 떼어 둔(무버퍼 직행) 동안은 시계를 건드리지 않는다.
        guard !displayDetached else { return }
        lastRateChangeAt = CACurrentMediaTime()
        rateChangeCount += 1
        synchronizer.setRate(rate, time: time)
    }

    /// 시계의 지금 시각(마이크로초). 시계가 멈춰 있으면 멈춘 시각을 돌려준다.
    private func clockUS() -> Int64 {
        let seconds = CMTimeGetSeconds(synchronizer.currentTime())
        guard seconds.isFinite else { return 0 }
        return Int64((seconds * 1_000_000).rounded())
    }

    private func checkPlayback() {
        // v0.3.11 빌드 18 · 클로드 #859 (규격 나) — 즉각 모드 무버퍼 직행 표시: 시계를 안 쓰므로
        // 버퍼 목표·멈춤·건너뛰기·isOutside 보너스 계산을 모두 쉰다(통계만 0 으로 내보낸다).
        if isDirectDisplay {
            if playbackState != .idle { playbackState = .idle }
            currentRate = 0.0
            aheadUS = 0
            publishBufferStats(targetUS: 0)
            return
        }
        guard let firstPTS = firstPTSUS else { return }
        let now = CACurrentMediaTime()

        // v0.3.4 — 목표는 모드가 정한다(부드러운 500ms · 즉각은 그림 간격+20ms). 버퍼가 말라 오른 만큼만 천천히 내린다.
        let floor = targetFloorUS
        let ceil = targetCeilUS
        if steadyTargetUS < floor { steadyTargetUS = floor }
        if steadyTargetUS > ceil { steadyTargetUS = ceil }
        if currentTargetUS != steadyTargetUS {
            currentTargetUS = steadyTargetUS
        }
        let target = currentTargetUS

        // 3분(180초) 동안 버퍼가 안 마르면 목표를 25ms 씩 완만하게 내린다.
        if now - lastUnderrunAt >= recoverSeconds {
            if steadyTargetUS > floor {
                steadyTargetUS = max(floor, steadyTargetUS - recoverStepUS)
            }
            lastUnderrunAt = now
        }

        let lowWater = lowWaterUS

        publishBufferStats(targetUS: target)

        // 소리 렌더러가 망가졌으면 여기서 바로 되살린다(콜백이 언제 올지 기다리지 않는다).
        // v0.3.11 — 즉각 모드는 소리 렌더러를 떼어 두었으니 건드리지 않는다.
        if mode != .instant && audioAttached { recoverAudioIfNeeded() }

        switch playbackState {
        case .idle:
            // 첫 샘플이 온 뒤 목표만큼 버퍼가 모이면 첫 PTS 시각에서 시계를 출발시킨다.
            aheadUS = max(0, maxEndUS - firstPTS)
            if maxEndUS - firstPTS >= target {
                playbackState = .playing
                changeRate(1.0, time: CMTime(value: firstPTS, timescale: 1_000_000))
                currentRate = 1.0
                lastStartAt = now
            }
        case .playing:
            let clock = clockUS()
            let ahead = maxEndUS - clock
            aheadUS = max(0, ahead)
            // v0.3.9 — 즉각 모드 히스테리시스: 출발 뒤 0.9초 동안은 버퍼가 얇아져도(0 < ahead < lowWater)
            // 시계를 세우지 않는다. 정말 바닥났을 때(ahead <= 0)만 세운다 — 2분에 1,200번 넘게 배율을
            // 바꾸며 소리·그림을 떨던 폭주를 줄인다(부드러운 모드는 예전 그대로).
            let instant = mode == .instant
            let empty = ahead <= 0
            let playedLongEnough = !instant
                || now - lastStartAt >= Double(StreamMode.instantMinPlayUS) / 1_000_000
            if ahead < lowWater && (empty || playedLongEnough) {
                // 버퍼가 말기 전에 시계를 세운다. 시계가 미디어 끝을 넘어서 있으면 끝보다 앞쪽에 다시 세운다.
                let pauseAt = clock <= maxEndUS ? clock : max(0, maxEndUS - lowWater)
                playbackState = .buffering
                changeRate(0.0, time: CMTime(value: pauseAt, timescale: 1_000_000))
                currentRate = 0.0
                underrunCount += 1
                underrunTimes.append(now)
                if underrunTimes.count > 8 { underrunTimes.removeFirst(underrunTimes.count - 8) }
                steadyTargetUS = min(ceil, steadyTargetUS + targetStepUS)
                lastUnderrunAt = now
            } else {
                // 아주 오래 밀렸을 때만(부드러운 2초·즉각 80ms(+30ms 데드밴드)) 최신 쪽으로 건너뛴다.
                let skipBand = skipBandUS
                let skipReady = !instant || now - lastRateChangeAt >= StreamMode.instantSkipCooldown
                if ahead > target + maxLeadUS + skipBand && skipReady {
                    let newTime = maxEndUS - target
                    if newTime > clock {
                        changeRate(1.0, time: CMTime(value: newTime, timescale: 1_000_000))
                        currentRate = 1.0
                        lastStartAt = now
                    }
                    smoothOverSince = nil
                } else if mode == .smooth, ahead > target + 500_000 {
                    // v0.3.10 · 클로드 #851-1 — 부드러운 모드: 목표보다 0.5초 넘게 앞선 채로 10초가 지나면 한 번 건너뛴다.
                    // (와이파이가 잠깐 막힐 때마다 그만큼 늦어진 채 남아 최대 2.5초까지 쌓이던 지연을 스스로 되돌린다.)
                    let since = smoothOverSince ?? now
                    if smoothOverSince == nil { smoothOverSince = since }
                    if now - since >= 10.0 {
                        let newTime = maxEndUS - target
                        if newTime > clock {
                            changeRate(1.0, time: CMTime(value: newTime, timescale: 1_000_000))
                            currentRate = 1.0
                            lastStartAt = now
                        }
                        smoothOverSince = nil
                    }
                } else {
                    smoothOverSince = nil
                }
            }
        case .buffering:
            // 시계를 세운 시각(clockUS)부터 목표만큼 다시 모이면 재개한다.
            // v0.3.10 · 클로드 #846-4 — 집 안 LAN 즉각 모드는 첫 멈춤 뒤 바로 목표만큼만 모이면 재개(빠른 반응),
            // 2초 안에 두 번째 멈춤이 왔을 때만 +40ms 여유.
            let clock = clockUS()
            aheadUS = max(0, maxEndUS - clock)
            let resumeNeed = target + resumeMarginUS(at: now)
            if maxEndUS - clock >= resumeNeed {
                playbackState = .playing
                changeRate(1.0, time: CMTime(value: clock, timescale: 1_000_000))
                currentRate = 1.0
                lastStartAt = now
            }
        }
    }

    /// 연결 정보 카드에 보여 줄 (멈춤 횟수, 목표 ms) 를 바뀔 때만 메인 스레드로 보낸다.
    private func publishBufferStats(targetUS: Int64) {
        let targetMS = Int((targetUS + 500) / 1000)   // 반올림한 ms
        if targetMS != currentTargetMS { currentTargetMS = targetMS }
        let underruns = underrunCount
        // v0.3.8 — 메인 스레드(통계 전송·`ahead` 질의)가 잠금만으로 읽어 갈 스냅샷.
        statsLock.lock()
        publishedAheadUS = aheadUS
        publishedStats = StreamStats(bufferMS: Int(max(0, aheadUS) / 1000),
                                     targetMS: targetMS,
                                     stalls: underruns,
                                     flushes: flushCount,
                                     rateChanges: rateChangeCount)
        statsLock.unlock()
        if underruns == publishedUnderruns && targetMS == publishedTargetMS { return }
        publishedUnderruns = underruns
        publishedTargetMS = targetMS
        DispatchQueue.main.async { [weak self] in
            self?.onBufferStats?(underruns, targetMS)
        }
    }

    // MARK: - 재생 큐

    /// 영상 큐를 비울 수 있을 만큼 비운다. 렌더러가 받을 준비가 됐으면 바로 넣고,
    /// 아니면 준비될 때까지 한 번만 `requestMediaDataWhenReady`를 걸어 둔다.
    private func pumpVideo() {
        drainVideo()
        guard !videoQueue.isEmpty, !videoPolling, !displayLayer.isReadyForMoreMediaData else { return }
        videoPolling = true
        displayLayer.requestMediaDataWhenReady(on: renderQueue) { [weak self] in
            guard let self = self else { return }
            self.drainVideo()
            if self.videoQueue.isEmpty {
                self.videoPolling = false
                self.displayLayer.stopRequestingMediaData()
            }
        }
    }

    private func drainVideo() {
        if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
            recoverVideo()
        }
        // v0.3.11 빌드 18 · 클로드 #859 (규격 나) — 즉각 모드 무버퍼 즉시 표시:
        // displayLayer 가 시계에서 떨어져 있으니 도착한 모든 그림에 DisplayImmediately 를 달아 곧바로 넣는다.
        if isDirectDisplay {
            while displayLayer.isReadyForMoreMediaData, !videoQueue.isEmpty {
                let buffer = videoQueue.removeFirst()
                markDisplayImmediately(buffer)
                showDisplayIfNeededLocked()
                displayLayer.enqueue(buffer)
                routeToExternalLocked(buffer)
                if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
                    recoverVideo()
                    break
                }
            }
            return
        }
        let clockNow = clockUS()
        let instant = mode == .instant
        // v0.3.11 — 즉각 모드는 시계보다 40ms 넘게 지난 옛 그림은 버려 최신 그림만 그린다(부드러운 모드는 120ms).
        let staleWindow: Int64 = instant ? 40_000 : 120_000
        while displayLayer.isReadyForMoreMediaData, !videoQueue.isEmpty {
            let buffer = videoQueue.removeFirst()
            // v0.3.10 — 재생 중 시계보다 한참 지난(밀린) 프레임은 그리지 않고 버린다(쌓여 점점 버벅이는 것 방지).
            if playbackState == .playing, bufferEndUS(buffer) < clockNow - staleWindow { continue }
            // v0.3.11 — 즉각 모드: 표시 시각이 이미 지난 그림은 시계를 기다리지 않고 바로 띄운다(low-latency).
            if instant, playbackState == .playing, bufferStartUS(buffer) <= clockNow {
                markDisplayImmediately(buffer)
            }
            // v0.3.7 — 숨겨 뒀던 화면 레이어는 다음 새 그림이 들어올 때 다시 보인다.
            showDisplayIfNeededLocked()
            displayLayer.enqueue(buffer)
            routeToExternalLocked(buffer)
            if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
                recoverVideo()
                break
            }
        }
    }

    // MARK: - v0.3.12 빌드 22 — TV 레이어로 같은 그림 보내기

    /// renderQueue 위 — 아이패드 레이어로 보낸 그림의 복사본을 TV 레이어 큐에 넣는다.
    /// TV 레이어는 스트림 중간에 붙을 수 있어 첫 키프레임부터 받는다(PC 가 0.5초마다 키프레임을 보낸다).
    private func routeToExternalLocked(_ buffer: CMSampleBuffer) {
        guard externalSinkEnabled else { return }
        if externalWaitingForKeyframe {
            guard isSyncSample(buffer) else { return }
            externalWaitingForKeyframe = false
        }
        guard let copy = copySampleBuffer(buffer) else { return }
        if displayDetached { markDisplayImmediately(copy) }
        externalQueue.append(copy)
        if externalQueue.count > maxExternalQueueCount {
            // TV 레이어가 오래 막히면 큐를 비우고 다음 키프레임부터 다시 잡는다.
            stopExternalAndFlushLocked()
            return
        }
        pumpExternalLocked()
    }

    /// 원본 버퍼(압축 데이터)를 공유하는 복사본 — TV 레이어와 아이패드 레이어가 따로 큐를 가진다.
    private func copySampleBuffer(_ buffer: CMSampleBuffer) -> CMSampleBuffer? {
        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateCopy(allocator: kCFAllocatorDefault, sampleBuffer: buffer, sampleBufferOut: &copy)
        guard status == noErr else { return nil }
        return copy
    }

    private func pumpExternalLocked() {
        guard externalSinkEnabled else { return }
        drainExternalLocked()
        guard !externalQueue.isEmpty, !externalPolling, !externalDisplayLayer.isReadyForMoreMediaData else { return }
        externalPolling = true
        externalDisplayLayer.requestMediaDataWhenReady(on: renderQueue) { [weak self] in
            guard let self = self else { return }
            self.drainExternalLocked()
            if self.externalQueue.isEmpty {
                self.externalPolling = false
                self.externalDisplayLayer.stopRequestingMediaData()
            }
        }
    }

    private func drainExternalLocked() {
        guard externalSinkEnabled else { return }
        if externalDisplayLayer.status == .failed || externalDisplayLayer.requiresFlushToResumeDecoding {
            // TV 레이어 디코더가 망가졌으면 비우고 다음 키프레임부터 다시 보낸다.
            stopExternalAndFlushLocked()
            return
        }
        while externalDisplayLayer.isReadyForMoreMediaData, !externalQueue.isEmpty {
            let buffer = externalQueue.removeFirst()
            showDisplayIfNeededLocked()
            externalDisplayLayer.enqueue(buffer)
            if externalDisplayLayer.status == .failed || externalDisplayLayer.requiresFlushToResumeDecoding {
                stopExternalAndFlushLocked()
                break
            }
        }
    }

    /// 디코더가 망가졌을 때: 비우고 다음 키프레임부터 다시 받는다.
    private func recoverVideo() {
        if videoPolling {
            videoPolling = false
            displayLayer.stopRequestingMediaData()
        }
        displayLayer.flush()
        videoQueue.removeAll()
        waitingForKeyframe = true
        if playbackState == .playing {
            steadyTargetUS = min(targetCeilUS, steadyTargetUS + recoverStepUS)
            lastUnderrunAt = CACurrentMediaTime()
        }
        // v0.3.10 — 디코더 복구가 10초 안에 잇달아 일어나면 소켓을 새로 열어 키프레임부터 깨끗이 받는다.
        let now = CACurrentMediaTime()
        if now - lastRecoverAt > 10 { recoverCount = 0 }
        lastRecoverAt = now
        recoverCount += 1
        if recoverCount >= 4, !reopenRequested {
            reopenRequested = true
            DispatchQueue.main.async { [weak self] in self?.onNeedsReopen?() }
        }
    }

    /// 소리 렌더러가 망가졌을 때: 비우고 다음 소리부터 다시 받는다(영상 시계는 그대로).
    private func recoverAudioIfNeeded() {
        guard mode != .instant, audioAttached else { return }
        guard audioRenderer.status == .failed else { return }
        if audioPolling {
            audioPolling = false
            audioRenderer.stopRequestingMediaData()
        }
        audioRenderer.flush()
        audioQueue.removeAll()
    }

    /// v0.3.3 — 오디오 세션 중단이 끝나거나 출력 경로가 바뀌었을 때(DuckCastSession 이 부른다).
    /// 쌓여 있던 옛 소리를 버리고 다음 소리부터 새 장치로 채운다(영상 시계는 그대로).
    func recoverAudio() {
        renderQueue.async { [weak self] in
            guard let self = self, self.mode != .instant, self.audioAttached else { return }
            if self.audioPolling {
                self.audioPolling = false
                self.audioRenderer.stopRequestingMediaData()
            }
            self.audioRenderer.flush()
            self.audioQueue.removeAll()
            self.recentAudio.removeAll()
            if self.playbackState == .playing {
                self.steadyTargetUS = min(self.targetCeilUS, self.steadyTargetUS + self.recoverStepUS)
                self.lastUnderrunAt = CACurrentMediaTime()
            }
        }
    }

    /// v0.3.4 — 시스템이 소리 렌더러를 자동으로 비웠을 때(AVSampleBufferAudioRendererWasFlushedAutomatically).
    /// 그냥 비우기만 하면 담아 둔 만큼(수백 ms) 소리가 비므로, 최근 1초 남짓 들고 있던 조각 가운데
    /// 지금 시계 이후의 것을 다시 넣고 이어서 보낸다(PC v0.10.3 · 클로드 #767).
    private func handleAudioFlushed() {
        guard mode != .instant, audioAttached else { return }
        flushCount += 1
        if audioPolling {
            audioPolling = false
            audioRenderer.stopRequestingMediaData()
        }
        audioRenderer.flush()
        let now = clockUS()
        var restore: [CMSampleBuffer] = []
        for buffer in recentAudio where bufferEndUS(buffer) > now {
            restore.append(buffer)
        }
        let pending = audioQueue
        audioQueue = restore
        for buffer in pending {
            if let last = audioQueue.last,
               CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(buffer),
                             CMSampleBufferGetPresentationTimeStamp(last)) <= 0 {
                continue
            }
            audioQueue.append(buffer)
        }
        // 우리가 시계 배율을 바꿔서 생긴 flush 는 흔한 일이라 목표를 올리지 않는다.
        // 전화·경로 변경처럼 바깥 이유로 비워졌을 때만 여유를 조금 늘린다.
        if playbackState == .playing, CACurrentMediaTime() - lastRateChangeAt > 0.6 {
            steadyTargetUS = min(targetCeilUS, steadyTargetUS + recoverStepUS)
            lastUnderrunAt = CACurrentMediaTime()
        }
        if !audioQueue.isEmpty {
            pumpAudio()
        }
    }

    private func pumpAudio() {
        guard mode != .instant, audioAttached else { return }
        drainAudio()
        guard !audioQueue.isEmpty, !audioPolling, !audioRenderer.isReadyForMoreMediaData else { return }
        audioPolling = true
        audioRenderer.requestMediaDataWhenReady(on: renderQueue) { [weak self] in
            guard let self = self else { return }
            self.drainAudio()
            if self.audioQueue.isEmpty {
                self.audioPolling = false
                self.audioRenderer.stopRequestingMediaData()
            }
        }
    }

    private func drainAudio() {
        guard mode != .instant else { return }
        if audioRenderer.status == .failed {
            recoverAudioIfNeeded()
            return
        }
        let nowUS = clockUS()
        while audioRenderer.isReadyForMoreMediaData, !audioQueue.isEmpty {
            let buffer = audioQueue.removeFirst()
            // 재생 중 시계보다 이미 한참 지난 소리는 건너뛴다(앞당기기 뒤 소리가 몰려 나오지 않게).
            // v0.3.3 — 20ms 는 너무 빡빡해 작은 흔들림에도 소리 조각을 버려 끊김처럼 들렸다. 50ms 로 늘린다.
            if playbackState == .playing, bufferEndUS(buffer) < nowUS - 50_000 {
                continue
            }
            audioRenderer.enqueue(buffer)
            holdRecentAudio(buffer)
        }
    }

    /// 최근 1.2초 남짓한 소리 조각만 들고 있는다(자동 flush 때 다시 채우려고).
    private func holdRecentAudio(_ buffer: CMSampleBuffer) {
        recentAudio.append(buffer)
        guard let last = recentAudio.last else { return }
        let cutoff = bufferEndUS(last) - recentAudioWindowUS
        while let first = recentAudio.first, bufferEndUS(first) < cutoff {
            recentAudio.removeFirst()
        }
    }

    private func bufferEndUS(_ buffer: CMSampleBuffer) -> Int64 {
        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
        let duration = CMTimeGetSeconds(CMSampleBufferGetDuration(buffer))
        guard pts.isFinite, duration.isFinite else { return 0 }
        return Int64(((pts + duration) * 1_000_000).rounded())
    }

    private func stopPollingLocked() {
        if videoPolling {
            videoPolling = false
            displayLayer.stopRequestingMediaData()
        }
        if audioPolling {
            audioPolling = false
            audioRenderer.stopRequestingMediaData()
        }
    }

    // MARK: - CMSampleBuffer 만들기

    private func makeSampleBuffer(sample: FragmentedMP4Parser.Sample, ptsUS: Int64, dtsUS: Int64) -> CMSampleBuffer? {
        let length = sample.data.count
        guard length > 0 else { return nil }

        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: length,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: length,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == noErr, let block = blockBuffer else { return nil }

        let replaceStatus: OSStatus = sample.data.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block,
                                                 offsetIntoDestination: 0, dataLength: length)
        }
        guard replaceStatus == noErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: max(1, sample.durationUS), timescale: 1_000_000),
            presentationTimeStamp: CMTime(value: ptsUS, timescale: 1_000_000),
            decodeTimeStamp: CMTime(value: dtsUS, timescale: 1_000_000)
        )
        var sampleSize = length
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: sample.format,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr else { return nil }
        return sampleBuffer
    }

    private func markNotSync(_ sampleBuffer: CMSampleBuffer) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
              CFArrayGetCount(attachments) > 0 else {
            return
        }
        let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(dictionary,
                             Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                             Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }

    /// v0.3.11 — 표시 시각이 이미 지난 그림을 시계를 기다리지 않고 바로 띄우게 표시한다(즉각 모드 low-latency).
    private func markDisplayImmediately(_ sampleBuffer: CMSampleBuffer) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
              CFArrayGetCount(attachments) > 0 else {
            return
        }
        let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(dictionary,
                             Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                             Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
}
