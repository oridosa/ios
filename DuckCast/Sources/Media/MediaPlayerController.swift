import Foundation
import AVFoundation
import Combine
import UIKit
import MediaPlayer

/// AVPlayer 로 바로 트는 영상 두 가지를 다룬다.
/// - PC 가 영상 링크를 재생 중일 때의 HLS(`/state.vod.hls`) — AVPlayer 가 원본 비율로, AirPlay 로 TV 출력.
/// - 파일 목록에서 고른 PC 파일 바로 재생(`duckfile://` + FileResourceLoader).
///
/// v0.3.8 (클로드 #837 · AirPlay · 새로고침)
/// - `AVPlayer` 자체를 새로 만들 수 있다(`hardReset`). [새로고침]·[다시 연결] 때 실패한 아이템·AirPlay 경로가
///   남지 않아 앱을 껐다 켠 것과 같은 상태가 된다.
/// - 아이템이 실패하면(시간 초과 등) 두 번까지 스스로 다시 열어 보고, 그래도 안 되면 까닭을 친근한 문구로
///   보여 주고 `[다시 시도]`(`retryNow`)를 남긴다. 예전에는 실패한 아이템이 그대로 남아 새로고침해도 안 열렸다.
/// - AirPlay(TV) 로 직접 보내는 중인지(`isExternalPlaybackActive`)를 관찰해 안내 문구를 바꾼다.
final class MediaPlayerController: NSObject, ObservableObject {
    /// v0.3.8 — `hardReset` 에서 새 AVPlayer 로 바꿔 끼운다.
    private(set) var player = AVPlayer()

    @Published var isActive = false
    @Published var isHLS = false
    @Published var isPlaying = false
    @Published var title = ""
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var failedMessage: String?
    @Published var isLoading = false
    /// v0.3.8 — AirPlay(TV) 로 직접 송출 중인지(`player.isExternalPlaybackActive`).
    @Published var isExternalPlaybackActive = false
    /// v0.3.10 — 재생바(시크바)에 표시할 미리 받아 둔(버퍼) 구간. 표시 시간(전체 기준, 초).
    @Published var bufferedRanges: [ClosedRange<Double>] = []
    /// v0.3.11 — 지금 트는 영상의 원본 크기(`AVPlayerItem.presentationSize`). 링크 재생 화면에서
    /// 영상 바깥 검은 여백(레터박스)을 누르면 도구(사이드바)를 접는 데 쓴다.
    @Published var videoSize: CGSize = .zero
    /// v0.3.3 · PC v0.10.2 — 조각 0초가 원본의 몇 초인지(`/state.vod.start`).
    @Published var startOffset: Double = 0
    /// 만들어 둔 조각 길이(`/state.vod.media`). 이 너머로 시크할 때는 PC 에 다시 요청한다.
    @Published var mediaSpan: Double = 0
    /// 전체 영상 길이(`/state.duration`).
    @Published var totalDuration: Double = 0

    /// 플레이어에 보여 줄 시간 — HLS 는 `vod.start + currentTime`.
    var displayTime: Double {
        max(0, (isHLS ? startOffset : 0) + currentTime)
    }

    /// 전체 길이는 `/state.duration`(없으면 플레이어가 읽은 길이).
    var displayDuration: Double {
        totalDuration > 0 ? totalDuration : duration
    }

    /// 지금 재생 위치에서 앞으로 받아 둔 양(초). `/state` 의 ahead 로 보낸다.
    private(set) var playbackAhead: Double = 0
    /// 새 HLS 가 준비(:readyToPlay)되면 자동으로 옮겨 갈 자리(로컬 초).
    private var pendingStartSeek: Double?

    private var timeObserver: Any?
    private var timeControlObservation: NSKeyValueObservation?
    private var externalPlaybackObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var resourceLoader: FileResourceLoader?
    private var hlsURL: URL?
    private var currentSource: FilePlaybackSource?

    /// v0.3.8 — 실패한 아이템을 스스로 다시 여는 횟수와 예약.
    private var autoRetryCount = 0
    private var retryWork: DispatchWorkItem?
    private static let maxAutoRetries = 2

    // MARK: - v0.3.10 — 버퍼 구간 · 재생 정체(스톨) 자동 복구
    /// 재생바에 미리 받아 둔 구간을 그리려고 `AVPlayerItem.loadedTimeRanges` 를 지켜본다.
    private var loadedRangesObservation: NSKeyValueObservation?
    private var presentationSizeObservation: NSKeyValueObservation?
    private var stalledObserver: NSObjectProtocol?
    /// 사용자가 재생을 원하는 상태인지(일시정지·끝남·실패와 구분).
    private var wantsPlayback = false
    /// 마지막으로 재생 시각이 움직인 때(초).
    private var lastObservedTime: Double = -1
    private var lastProgressAt = Date()
    /// 스톨로 아이템을 다시 연 횟수와 마지막 시각.
    private var stallRecoveryCount = 0
    private var lastStallRecoveryAt = Date.distantPast
    /// 시스템이 `AVPlayerItemPlaybackStalled` 를 보낸 시각.
    private var stalledNoticeAt: Date?
    private static let stallThreshold: TimeInterval = 5.0
    private static let stalledNoticeThreshold: TimeInterval = 2.5
    private static let maxStallRecoveries = 4
    /// v0.3.10 — 멈춤이 길어져 PC 에도 다시 만들어 달라고 알린다(두 번째 복구부터).
    var onStallNudge: (() -> Void)?
    /// v0.3.12 — 영상이 끝까지 재생됐을 때(반복 재생 판단용 — DuckCastSession 이 받는다).
    var onPlaybackEnded: (() -> Void)?
    /// v0.3.13 빌드 25 — 링크 영상(HLS)이 PC 가 알려 준 전체 길이(`/state.duration`)보다 먼저 끝났을 때.
    /// (끝난 원본 시간, PC 가 알려 준 전체 길이) — 진단 안내용.
    var onPlaybackEndedEarly: ((Double, Double) -> Void)?
    /// v0.3.12 — 지금 아이템이 끝까지 재생됐는지(끝난 뒤 새 트랙 주소가 오면 자동 재생).
    private var reachedEnd = false
    /// v0.3.13 빌드 26 · 클로드 #888 — 끝 알림이 전체 길이보다 3초 넘게 모자랄 때
    /// 같은 자리·같은 주소에서 다시 열어 본 표시(`주소|끝난 자리`). 같은 자리에서 또 오면 그때는 진짜 끝으로 본다.
    private var lastEarlyEndRetryKey = ""
    /// v0.3.13 빌드 26 · 클로드 #888 — 진단 로그용: 오디오 세션 끊김(interruption)을 마지막으로 받은 시각.
    private var lastInterruptionAt: Date?
    private var interruptionObserver: NSObjectProtocol?

    // MARK: - v0.3.12 빌드 20 — 백그라운드·잠금화면·다른 앱 전환에서도 링크 영상 AirPlay 유지
    /// 백그라운드에서 영상을 살려 두는 동안의 임시 여유 시간(오디오 백그라운드 모드가 이어 가고,
    /// 버퍼링 같은 짧은 틈에 앱이 바로 재워지지 않게 한다).
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// 앱이 지금 뒤에 있는지(복귀 처리 중복 방지).
    private var appBackgrounded = false
    /// 링크 영상이 재생 중(AirPlay 포함)이라 백그라운드에서도 AVPlayer·오디오 세션을 살려 둔 상태인지.
    private(set) var backgroundKeepAlive = false
    /// v0.3.12 빌드 20 — 앱이 앞으로 돌아올 때마다 올라간다. `AVPlayerLayerView` 가 이 값이 바뀌면
    /// 영상 레이어를 다시 붙인다(백그라운드 뒤 빈 화면 방지 · 외부 재생 AirPlay 중엔 player 를 건드리지 않는다).
    @Published var layerReattachTick = 0
    /// v0.3.12 빌드 20 — 앱이 앞으로 돌아올 때마다 올라간다. `MediaPlayerOverlay` 가 진행바·재생 버튼·
    /// 반복 버튼을 현재 재생 위치에 맞춰 다시 그리고 자동 숨김을 다시 건다.
    @Published var foregroundSyncTick = 0
    /// v0.3.10 · PC v0.10.8 (클로드 #851 규격 나) — PC 가 끊긴 영상을 다시 잇는 중(`vod.mending`).
    /// 그동안은 스톨 자동 복구(포기·다시 열기)를 멈추고 새 hls 주소가 오길 기다린다.
    private(set) var mending = false

    // MARK: - v0.3.11 — 시스템 '지금 재생 중'(MPNowPlayingInfoCenter) · 리모컨 명령
    /// v0.3.11 — AirPlay 팝업 맨 위에 '재생 중이 아님'으로 뜨던 문제.
    /// AVPlayerLayer 로 직접 그리면 iOS 가 '지금 재생 중' 정보를 모른 채 남아, AirPlay 를 고르면
    /// 영상이 아니라 시스템 소리 출력만 TV 로 보내졌다(TV 가 거대한 🎵 로 대기).
    /// 재생 중인 영상의 제목·시간·상태를 '지금 재생 중'에 등록해 AirPlay 팝업이 실제 영상으로 인식하게 한다.
    private var lastNowPlayingAt = Date.distantPast
    private var lastNowPlayingKey = ""

    override init() {
        super.init()
        installRemoteCommands()
        installInterruptionObserver()
        installPlayer()
    }

    /// v0.3.13 빌드 26 · 클로드 #888 — 끝 알림 진단에 “그때 오디오 세션이 끊겼었는지”를 적으려고 시각만 적어 둔다.
    /// (오디오 세션 복구 자체는 `DuckCastSession.handleAudioInterruption` 이 한다.)
    private func installInterruptionObserver() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.lastInterruptionAt = Date()
        }
    }

    private func installRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.remotePlay() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.remotePause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                self?.togglePlay()
                self?.publishNowPlaying(force: true)
            }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self = self, let change = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            DispatchQueue.main.async { self.seek(to: change.positionTime) }
            return .success
        }
    }

    private func remotePlay() {
        guard player.currentItem != nil else { return }
        wantsPlayback = true
        lastProgressAt = Date()
        stalledNoticeAt = nil
        // v0.3.12 빌드 20 — 잠금화면·제어센터에서 재생을 다시 눌렀을 때도 영화 재생 오디오 세션을 잡는다.
        activatePlaybackAudioSession()
        player.play()
        publishNowPlaying(force: true)
    }

    // MARK: - v0.3.12 빌드 20 — 백그라운드/복귀

    /// 앱이 백그라운드(화면 잠금·다른 앱 전환)로 갈 때 `DuckCastSession.handleAppBackground` 가 부른다.
    /// - 링크 영상이 재생 중이거나 AirPlay 외부 재생 중이면 `AVPlayer` 를 **일시정지하지 않는다**.
    ///   오디오 세션을 `.playback`/`.moviePlayback` 으로 잡아 두어 `UIBackgroundModes: audio` 와 함께
    ///   화면이 꺼지거나 다른 앱으로 가도 TV(AirPlay)·소리가 이어진다.
    /// - 영상이 없거나 일시정지 상태면 `false` 를 돌려주고, 세션이 오디오 세션을 내려 평소처럼 앱을 재우게 한다
    ///   (다른 앱 소리를 침범하거나 PC 화면 스트림이 백그라운드에서 계속 돌지 않게).
    @discardableResult
    func handleAppBackground() -> Bool {
        appBackgrounded = true
        guard isActive, player.currentItem != nil else {
            backgroundKeepAlive = false
            return false
        }
        let playing = wantsPlayback
            || player.timeControlStatus == .playing
            || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            || (isExternalPlaybackActive && player.timeControlStatus != .paused)
        guard playing else {
            backgroundKeepAlive = false
            return false
        }
        backgroundKeepAlive = true
        activatePlaybackAudioSession()
        publishNowPlaying(force: true)
        beginBackgroundTaskIfNeeded()
        return true
    }

    /// 앱이 다시 앞으로 나왔을 때(잠금 해제·다른 앱에서 복귀).
    /// 영상 레이어를 다시 붙이고, 진행바·재생 버튼·반복 버튼이 현재 재생 위치를 보이도록 상태를 맞춘다.
    func handleAppForeground() {
        let wasBackground = appBackgrounded || backgroundKeepAlive
        appBackgrounded = false
        let kept = backgroundKeepAlive
        backgroundKeepAlive = false
        endBackgroundTask()
        guard wasBackground else { return }
        guard isActive else {
            foregroundSyncTick &+= 1
            return
        }
        if kept {
            // 백그라운드에서 이어서 재생하던 링크 영상 — 오디오 세션이 풀리지 않았는지 다시 잡는다.
            activatePlaybackAudioSession()
            if wantsPlayback && player.timeControlStatus == .paused && !reachedEnd {
                player.play()
            }
        }
        syncStateFromPlayer()
        lastProgressAt = Date()
        stalledNoticeAt = nil
        lastObservedTime = -1
        // 백그라운드 동안 AVPlayerLayer 연결이 풀려 빈 화면으로 남지 않게 다시 붙이라고 알린다.
        // (백그라운드로 갈 때 `playerLayer.player` 를 nil 로 만들지 않는다 — AirPlay 송출 유지.)
        layerReattachTick &+= 1
        foregroundSyncTick &+= 1
        publishNowPlaying(force: true)
    }

    private func beginBackgroundTaskIfNeeded() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "DuckCast.AirPlay") { [weak self] in
            // 만료 — 이어 가는 재생은 오디오 백그라운드 모드가 맡고, 여기서는 임시 여유 시간만 반납한다.
            DispatchQueue.main.async { self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        let id = backgroundTask
        backgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    /// 플레이어의 실제 상태(현재 위치·길이·재생 여부·버퍼·화면 크기)를 발행 값에 다시 맞춘다.
    private func syncStateFromPlayer() {
        let sec = player.currentTime().seconds
        if sec.isFinite { currentTime = max(0, sec) }
        if let item = player.currentItem {
            let total = item.duration.seconds
            if total.isFinite && total > 0 { duration = total }
            refreshBufferedRanges(item)
            playbackAhead = computeAhead()
            let size = item.presentationSize
            if size.width > 1, size.height > 1, videoSize != size { videoSize = size }
        }
        isPlaying = player.timeControlStatus == .playing
        isExternalPlaybackActive = player.isExternalPlaybackActive
    }

    private func remotePause() {
        wantsPlayback = false
        player.pause()
        publishNowPlaying(force: true)
    }

    /// `MPNowPlayingInfoCenter` 에 지금 재생 중인 영상(영상 종류·제목·시간·재생 상태)을 알린다.
    /// `force` 가 아니면 0.9초에 한 번, 값이 바뀔 때만 쓴다.
    private func publishNowPlaying(force: Bool = false) {
        if !isActive {
            if force || lastNowPlayingKey != "clear" {
                lastNowPlayingKey = "clear"
                MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
                MPNowPlayingInfoCenter.default().playbackState = .stopped
            }
            return
        }
        let now = Date()
        if !force, now.timeIntervalSince(lastNowPlayingAt) < 0.9 { return }
        lastNowPlayingAt = now
        let playing = player.timeControlStatus == .playing
            || (wantsPlayback && player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
        let key = "\(title)|\(Int(displayTime))|\(playing)"
        if !force, key == lastNowPlayingKey { return }
        lastNowPlayingKey = key
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = title.isEmpty ? "DuckCast 영상" : title
        info[MPMediaItemPropertyArtist] = "DuckCast"
        // 영상 종류로 등록해야 AirPlay 팝업·제어센터가 '영상 재생 중'으로 보여 준다.
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = displayTime
        if displayDuration > 0.1 { info[MPMediaItemPropertyPlaybackDuration] = displayDuration }
        if !isHLS { info[MPNowPlayingInfoPropertyIsLiveStream] = true }
        if let url = hlsURL { info[MPNowPlayingInfoPropertyAssetURL] = url.absoluteString }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }

    /// v0.3.11 — 링크 영상 재생에 맞는 오디오 세션(영화 재생 · AirPlay 옵션 없음).
    /// `DuckCastSession.configureAudioSession()` 과 같은 값으로 맞춰 서로 덮어쓰지 않게 한다.
    /// 특히 `.allowAirPlay` 를 빼서 시스템 소리 출력이 AirPlay 로 새어 TV 가 '음악 재생'으로 보는 일을 막는다.
    private func activatePlaybackAudioSession() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .moviePlayback {
            try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        }
        try? session.setActive(true)
    }

    deinit {
        retryWork?.cancel()
        removePlayerObservers()
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = stalledObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        statusObservation?.invalidate()
        loadedRangesObservation?.invalidate()
    }

    // MARK: - v0.3.8 — AVPlayer 만들기 · 관찰자

    /// 새 AVPlayer 를 만들고 주기 시계·상태 관찰자를 붙인다.
    private func installPlayer() {
        let next = AVPlayer()
        next.allowsExternalPlayback = true
        next.automaticallyWaitsToMinimizeStalling = true
        // v0.3.10 — AirPlay 로 TV 영상을 보낼 때(외부 화면이 살아 있을 때도) AVPlayer 가 외부 재생을 쓰게 둔다.
        // 예전 false 는 AirPlay 영상 송출이 오디오 경로에 묶여 TV 가 '음악 재생'으로 보던 원인 중 하나였다.
        next.usesExternalPlaybackWhileExternalScreenIsActive = true
        player = next
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = next.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            let seconds = time.seconds
            if seconds.isFinite {
                let sec = max(0, seconds)
                // v0.3.10 — 시각이 움직였으면 정체 시계를 다시 센다(스톨 자동 복구).
                if abs(sec - self.lastObservedTime) > 0.05 {
                    self.lastObservedTime = sec
                    self.lastProgressAt = Date()
                    self.stalledNoticeAt = nil
                    if Date().timeIntervalSince(self.lastStallRecoveryAt) > 10 { self.stallRecoveryCount = 0 }
                }
                if self.currentTime != sec { self.currentTime = sec }
            }
            if let item = self.player.currentItem {
                let total = item.duration.seconds
                if total.isFinite && total > 0 { self.duration = total }
            }
            self.refreshBufferedRanges(self.player.currentItem)
            self.playbackAhead = self.computeAhead()
            self.checkForStall()
            if let size = self.player.currentItem?.presentationSize, size.width > 1, size.height > 1,
               self.videoSize != size {
                self.videoSize = size
            }
            self.publishNowPlaying()
        }
        timeControlObservation = next.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] player, _ in
            DispatchQueue.main.async {
                self?.isPlaying = player.timeControlStatus == .playing
                self?.publishNowPlaying(force: true)
            }
        }
        externalPlaybackObservation = next.observe(\.isExternalPlaybackActive, options: [.new, .initial]) { [weak self] player, _ in
            DispatchQueue.main.async {
                self?.isExternalPlaybackActive = player.isExternalPlaybackActive
            }
        }
    }

    private func removePlayerObservers() {
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
            timeObserver = nil
        }
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        externalPlaybackObservation?.invalidate()
        externalPlaybackObservation = nil
    }

    private func computeAhead() -> Double {
        guard let item = player.currentItem else { return 0 }
        let now = player.currentTime().seconds
        guard now.isFinite else { return 0 }
        var best = 0.0
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let start = range.start.seconds
            let length = range.duration.seconds
            if start.isFinite, length.isFinite, now >= start - 0.6, now <= start + length {
                best = max(best, start + length - now)
            }
        }
        return max(0, best)
    }

    private func detachObservers() {
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
            endObserver = nil
        }
        if let observer = stalledObserver {
            NotificationCenter.default.removeObserver(observer)
            stalledObserver = nil
        }
        statusObservation?.invalidate()
        statusObservation = nil
        loadedRangesObservation?.invalidate()
        loadedRangesObservation = nil
        presentationSizeObservation?.invalidate()
        presentationSizeObservation = nil
    }

    /// v0.3.10 — `loadedTimeRanges` → 표시 시간(전체 기준)의 버퍼 구간으로 바꿔 재생바에 알린다.
    private func refreshBufferedRanges(_ item: AVPlayerItem?) {
        var ranges: [ClosedRange<Double>] = []
        if let item = item {
            let offset = isHLS ? startOffset : 0
            let total = displayDuration
            for value in item.loadedTimeRanges {
                let range = value.timeRangeValue
                let start = range.start.seconds
                let length = range.duration.seconds
                guard start.isFinite, length.isFinite, length > 0.01 else { continue }
                var lo = offset + start
                var hi = offset + start + length
                if lo < 0 { lo = 0 }
                if total > 0 { hi = min(hi, total) }
                if hi - lo > 0.05 { ranges.append(lo...hi) }
            }
            ranges.sort { $0.lowerBound < $1.lowerBound }
            var merged: [ClosedRange<Double>] = []
            for range in ranges {
                if let last = merged.last, range.lowerBound <= last.upperBound + 0.05 {
                    merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
                } else {
                    merged.append(range)
                }
            }
            ranges = merged
        }
        if ranges != bufferedRanges { bufferedRanges = ranges }
    }

    /// v0.3.10 — 재생을 원하는데 시각이 일정 시간(5초, 시스템 스톨 알림 뒤엔 2.5초) 멈춰 있으면
    /// 현재 위치를 보존한 채 새 `AVPlayerItem` 으로 다시 연다(화질을 바꾸면 풀리던 멈춤을 스스로 복구).
    /// 두 번째 복구부터는 PC 에도 지금 자리부터 다시 만들어 달라고 알린다(`onStallNudge`).
    private func checkForStall() {
        guard isActive, wantsPlayback, !isLoading,
              let item = player.currentItem, item.status == .readyToPlay else { return }
        // PC 가 끊긴 영상을 다시 잇는 중이면(규격 나) 고정 멈춤 오류로 보고 끄지 않고 기다린다.
        if mending {
            lastProgressAt = Date()
            return
        }
        let status = player.timeControlStatus
        // 시스템이 멈춰 둔 것(일시정지)은 우리가 원하는 재생이 아니므로 건드리지 않는다.
        guard status == .waitingToPlayAtSpecifiedRate || status == .playing else { return }
        let threshold = stalledNoticeAt != nil
            ? MediaPlayerController.stalledNoticeThreshold
            : MediaPlayerController.stallThreshold
        let frozen = Date().timeIntervalSince(lastProgressAt) >= threshold
        guard frozen else { return }
        if stallRecoveryCount >= MediaPlayerController.maxStallRecoveries {
            wantsPlayback = false
            isLoading = false
            failedMessage = "영상이 계속 멈춰 있어요. [다시 시도]를 눌러 주세요."
            return
        }
        stallRecoveryCount += 1
        lastStallRecoveryAt = Date()
        lastProgressAt = Date()      // 다음 판정까지 유예
        stalledNoticeAt = nil
        isLoading = true
        if stallRecoveryCount >= 2 { onStallNudge?() }
        reopenCurrentItem(keepPosition: true)
    }

    private func start(item: AVPlayerItem, title: String, hls: Bool, url: URL?,
                       autoPlay: Bool = true, resumeLocal: Double? = nil) {
        detachObservers()
        retryWork?.cancel()
        retryWork = nil
        // v0.3.11 — 링크 영상 재생 전에 영화 재생 세션으로 맞춘다(소리 출력이 AirPlay 로 새지 않게).
        activatePlaybackAudioSession()
        self.title = title
        self.isActive = true
        self.isHLS = hls
        self.hlsURL = url
        self.failedMessage = nil
        self.isLoading = true
        self.currentTime = 0
        self.duration = 0
        self.playbackAhead = 0
        self.pendingStartSeek = nil
        self.bufferedRanges = []
        self.wantsPlayback = autoPlay
        self.reachedEnd = false
        self.lastObservedTime = -1
        self.lastProgressAt = Date()
        self.stalledNoticeAt = nil
        // v0.3.12 — 새 조각이 준비되면 정확히 그 자리로 옮긴 뒤 재생한다(화질 전환 때 영상·소리 싱크 유지).
        if let resume = resumeLocal, resume > 0.05 {
            self.pendingStartSeek = resume
        }
        if !hls {
            // PC 화면 파일 바로 재생 — /state 의 vod 시작점·전체 길이는 쓰지 않는다.
            self.startOffset = 0
            self.mediaSpan = 0
            self.totalDuration = 0
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                               object: item, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            // v0.3.13 빌드 26 · 클로드 #888 — 끝 알림이 왔는데 전체 길이보다 3초 넘게 모자라면
            // 끝으로 보지 않고 같은 자리에서 한 번 다시 열어 본다(같은 자리·주소당 1회).
            if self.retryEarlyEndIfNeeded() { return }
            self.finishPlaybackAtEnd()
        }
        // v0.3.10 — 시스템이 스톨을 알려 주면 더 빨리(2.5초) 자동 복구를 시작한다.
        stalledObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled,
                                                                 object: item, queue: .main) { [weak self] _ in
            self?.stalledNoticeAt = Date()
        }
        // v0.3.10 — 미리 받아 둔(버퍼) 구간이 바뀔 때마다 재생바로 알린다.
        loadedRangesObservation = item.observe(\.loadedTimeRanges, options: [.new, .initial]) { [weak self] item, _ in
            DispatchQueue.main.async { self?.refreshBufferedRanges(item) }
        }
        // v0.3.11 — 영상 원본 크기(레터박스 여백 판정용).
        presentationSizeObservation = item.observe(\.presentationSize, options: [.new, .initial]) { [weak self] item, _ in
            let size = item.presentationSize
            guard size.width > 1, size.height > 1 else { return }
            DispatchQueue.main.async {
                guard let self = self, self.videoSize != size else { return }
                self.videoSize = size
            }
        }
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch item.status {
                case .readyToPlay:
                    self.isLoading = false
                    self.failedMessage = nil
                    self.autoRetryCount = 0
                    self.lastProgressAt = Date()
                    self.lastObservedTime = -1
                    self.stalledNoticeAt = nil
                    // v0.3.3 — 시크한 자리로 새 조각이 열리면 그 자리로 옮겨 간다.
                    // v0.3.12 — tolerance 0 으로 정확히 옮긴 뒤에 재생한다(옮기기 전에 소리만 먼저 나가 싱크가 밀리지 않게).
                    if let pending = self.pendingStartSeek {
                        self.pendingStartSeek = nil
                        self.seekExactThenResume(to: pending)
                    } else if self.wantsPlayback && self.player.timeControlStatus != .playing {
                        self.player.play()
                    }
                case .failed:
                    self.handleItemFailed(item.error)
                default:
                    break
                }
            }
        }
        player.replaceCurrentItem(with: item)
        // v0.3.12 — 옮길 자리가 있으면 준비되고 정확히 옮긴 뒤 재생한다.
        if pendingStartSeek != nil {
            player.pause()
        } else if autoPlay {
            player.play()
        }
        // v0.3.11 — AirPlay 팝업이 '재생 중이 아님'이 아니라 이 영상을 재생 중으로 알게 한다.
        publishNowPlaying(force: true)
    }

    /// 끝으로 인정된 재생 종료 처리: 상태를 끝으로 맞추고 조기 종료 안내·반복 판단을 세션에 넘긴다.
    private func finishPlaybackAtEnd() {
        isPlaying = false
        wantsPlayback = false
        reachedEnd = true
        publishNowPlaying(force: true)
        // v0.3.13 빌드 25 — 조각 목록이 `/state.duration` 보다 먼저 끝났는지 먼저 살펴본다.
        reportEarlyEndIfNeeded()
        // v0.3.12 — 반복 재생(한 곡 반복·전체 반복) 판단은 세션이 맡는다.
        onPlaybackEnded?()
    }

    /// v0.3.13 빌드 26 · 클로드 #888 — `AVPlayerItemDidPlayToEndTime` 이 왔는데 표시 시간이 전체 길이보다
    /// 3초 넘게 모자라면 끝으로 보지 않고 같은 자리에서 `reopenCurrentItem(keepPosition: true)` 를 한 번 시도한다.
    /// 같은 주소·같은 자리에서 또 끝 알림이 오면 그때는 진짜 끝으로 본다(무한 반복 방지).
    /// - Returns: 다시 열었으면 true(이번 끝 알림은 종료로 처리하지 않는다).
    private func retryEarlyEndIfNeeded() -> Bool {
        guard isHLS else { return false }
        let sec = player.currentTime().seconds
        if sec.isFinite { currentTime = max(0, sec) }
        let endedAt = displayTime
        let stated = displayDuration
        guard stated > 1, stated - endedAt > 3.0 else { return false }
        let key = "\(hlsURL?.absoluteString ?? "")|\(Int(endedAt.rounded()))"
        if lastEarlyEndRetryKey == key { return false }
        lastEarlyEndRetryKey = key
        logHLSEnd(event: "early-end-retry", endedAt: endedAt, stated: stated)
        reopenCurrentItem(keepPosition: true)
        return true
    }

    /// v0.3.13 빌드 25/26 — 링크 재생(HLS)이 PC 가 알려 준 전체 길이(`/state.duration`)보다 먼저 끝났는지 본다.
    /// 진단 한 줄(`hls-end`)을 남기고, 1.5초 넘게 짧으면 세션에 알려 한 번 안내한다.
    private func reportEarlyEndIfNeeded() {
        guard isHLS else { return }
        let sec = player.currentTime().seconds
        if sec.isFinite { currentTime = max(0, sec) }
        let endedAt = displayTime
        let stated = displayDuration
        logHLSEnd(event: "end", endedAt: endedAt, stated: stated)
        guard stated > 1, stated - endedAt > 1.5 else { return }
        onPlaybackEndedEarly?(endedAt, stated)
    }

    /// v0.3.13 빌드 26 · 클로드 #888 — `hls-end` 진단 한 줄.
    /// `seekableTimeRanges` 끝, `reasonForWaitingToPlay`, `item.errorLog()` 마지막 줄, 오디오 세션 끊김(interruption) 경과도 남긴다.
    private func logHLSEnd(event: String, endedAt: Double, stated: Double) {
        let item = player.currentItem
        let itemTotal = item?.duration.seconds ?? .nan
        let itemText = (itemTotal.isFinite && itemTotal > 0) ? String(format: "%.1f", itemTotal) : "inf"
        var seekableText = "-"
        if let last = item?.seekableTimeRanges.last?.timeRangeValue {
            let end = (isHLS ? startOffset : 0) + last.start.seconds + last.duration.seconds
            if end.isFinite { seekableText = String(format: "%.1f", end) }
        }
        let waiting = player.reasonForWaitingToPlay?.rawValue ?? "-"
        var errorLogText = "-"
        if let last = item?.errorLog()?.events.last {
            let comment = (last.errorComment ?? "").replacingOccurrences(of: "\n", with: " ")
            errorLogText = "\(last.errorDomain)(\(last.errorStatusCode)) \(comment.prefix(120))"
        }
        let interruptionText: String
        if let at = lastInterruptionAt {
            interruptionText = String(format: "%.1fs ago", Date().timeIntervalSince(at))
        } else {
            interruptionText = "-"
        }
        NSLog("[DuckCast] hls-end event=%@ at=%.1f stated=%.1f item=%@ vodStart=%.1f vodMedia=%.1f ahead=%.1f seekableEnd=%@ waiting=%@ err=%@ interruption=%@",
              event, endedAt, stated, itemText, startOffset, mediaSpan, computeAhead(),
              seekableText, waiting, errorLogText, interruptionText)
    }

    /// v0.3.12 — 정확한 자리(tolerance 0)로 옮긴 뒤 재생을 시작한다.
    private func seekExactThenResume(to seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        lastProgressAt = Date()
        stalledNoticeAt = nil
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.isActive else { return }
                self.lastProgressAt = Date()
                self.lastObservedTime = -1
                if self.wantsPlayback { self.player.play() }
                self.publishNowPlaying(force: true)
            }
        }
    }

    // MARK: - v0.3.8 — 실패한 영상: 두 번까지 스스로 재시도 · 친근한 문구 · [다시 시도]

    private func handleItemFailed(_ error: Error?) {
        // v0.3.8 — 실패한 아이템을 그대로 두면 `/state` 가 같은 HLS 주소를 다시 와도 playHLS 가 일찍 돌아가
        // 영영 안 열렸다(새로고침해도 그대로, 앱을 껐다 켜야 열리던 까닭). 이제 스스로 다시 연다.
        guard autoRetryCount < MediaPlayerController.maxAutoRetries else {
            isLoading = false
            failedMessage = describeItemError(error)
            return
        }
        autoRetryCount += 1
        let attempt = autoRetryCount
        failedMessage = nil
        isLoading = true
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isActive else { return }
            self.retryWork = nil
            self.reopenCurrentItem(keepPosition: true)
        }
        retryWork?.cancel()
        retryWork = work
        // 1차 0.8초, 2차 2초 뒤 다시 연다.
        let delay: TimeInterval = attempt == 1 ? 0.8 : 2.0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 지금 트던 영상(주소·파일)을 새 아이템으로 다시 연다.
    private func reopenCurrentItem(keepPosition: Bool) {
        guard isActive else { return }
        if isHLS, let url = hlsURL {
            let resume = keepPosition ? currentTime : 0
            let asset = AVURLAsset(url: url)
            let item = AVPlayerItem(asset: asset)
            let name = title.isEmpty ? "PC 영상" : title
            start(item: item, title: name, hls: true, url: url, resumeLocal: resume)
        } else if let source = currentSource {
            _ = playFile(source: source)
        }
    }

    /// 실패 화면의 `[다시 시도]`.
    func retryNow() {
        guard isActive else { return }
        retryWork?.cancel()
        retryWork = nil
        autoRetryCount = 0
        failedMessage = nil
        isLoading = true
        reopenCurrentItem(keepPosition: true)
    }

    /// AVPlayerItem 의 오류를 그대로("요청 시간이 초과되었습니다.") 보여 주지 않고 까닭을 풀어 쓴다.
    private func describeItemError(_ error: Error?) -> String {
        if let error = error {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorTimedOut {
                if isExternalPlaybackActive {
                    // v0.3.11 — TV 가 밖 주소(trycloudflare)로는 PC 영상을 받기 어렵다 — 집 안(같은 와이파이) 주소로 붙자고 안내.
                    let host = (hlsURL?.host ?? "").lowercased()
                    if host.hasSuffix("trycloudflare.com") {
                        return "TV(AirPlay)가 밖 주소로 영상을 받지 못했어요(시간 초과). 집 안에서는 같은 와이파이의 집 주소로 연결하면 TV 가 PC 에서 바로 받아요."
                    }
                    return "TV(AirPlay)가 PC의 영상 주소에서 받지 못했어요(시간 초과). 아이패드와 TV가 같은 와이파이인지, PC 방화벽에서 영상 포트를 열어 두었는지 확인해 주세요."
                }
                return "PC의 영상 주소에서 받지 못했어요(시간 초과). 같은 와이파이인지, PC 덕캐스트가 링크 영상을 보내고 있는지 확인해 주세요."
            }
            if ns.domain == NSURLErrorDomain
                && (ns.code == NSURLErrorCannotConnectToHost || ns.code == NSURLErrorNetworkConnectionLost
                    || ns.code == NSURLErrorNotConnectedToInternet) {
                return "PC의 영상 주소에 연결하지 못했어요. PC 덕캐스트와 같은 와이파이인지 확인해 주세요."
            }
            let text = error.localizedDescription
            if !text.isEmpty { return text }
        }
        return "영상을 열지 못했어요."
    }

    /// PC 가 영상 링크를 조각(HLS)으로 내보내고 있으면 그 주소를 바로 재생한다.
    /// v0.3.12 — 화질을 바꾸거나 끊긴 영상을 다시 이어 **주소가 바뀌면** `AVPlayer` 시계까지 통째로 새로 만들고,
    /// 보던 자리(`resumeLocal`)로 tolerance 0 시크한 뒤 재생한다.
    /// (예전에는 같은 AVPlayer 의 아이템만 갈아 끼워 옛 시계·오디오 타임라인이 남아 입과 영상이 어긋났다 —
    ///  새로고침하면 새 AVPlayer 가 만들어져 풀리던 증상.)
    func playHLS(url: URL, title: String, resumeLocal: Double? = nil) {
        if isActive && isHLS && hlsURL == url {
            if !title.isEmpty { self.title = title }
            return
        }
        let switching = isActive && isHLS
        // v0.3.12 — 화질 전환은 보던 상태(재생/일시정지)를 잇고, 끝난 영상 뒤 새 트랙은 다시 재생한다.
        let wantPlay = switching ? (wantsPlayback || reachedEnd) : true
        // 이전 파일 바로 재생 로더가 있으면 정리.
        resourceLoader?.cancelAll()
        resourceLoader = nil
        currentSource = nil
        autoRetryCount = 0
        stallRecoveryCount = 0
        if switching {
            rebuildPlayerForSwitch()
        }
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        start(item: item, title: title.isEmpty ? "PC 영상" : title, hls: true, url: url,
              autoPlay: wantPlay, resumeLocal: switching ? resumeLocal : nil)
    }

    /// v0.3.12 — 화질 전환 때 `AVPlayer` 자체(시계·시킹·출력 파이프라인)를 새로 만든다.
    /// 기존 플레이어의 옛 아이템·시계가 남아 새 조각의 소리·영상이 어긋나지 않게 한다.
    private func rebuildPlayerForSwitch() {
        retryWork?.cancel()
        retryWork = nil
        removePlayerObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        installPlayer()
        currentTime = 0
        duration = 0
        playbackAhead = 0
        bufferedRanges = []
        lastObservedTime = -1
        lastProgressAt = Date()
        stalledNoticeAt = nil
        isLoading = true
        failedMessage = nil
        autoRetryCount = 0
    }

    /// v0.3.12 — 한 곡 반복: 끝난 영상을 처음으로 되돌려 다시 재생한다.
    func replayFromStart() {
        guard isActive, player.currentItem != nil else { return }
        wantsPlayback = true
        reachedEnd = false
        lastProgressAt = Date()
        lastObservedTime = -1
        stalledNoticeAt = nil
        isLoading = false
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.isActive else { return }
                self.lastProgressAt = Date()
                self.player.play()
                self.publishNowPlaying(force: true)
            }
        }
    }

    /// v0.3.3 — `/state.vod` 의 시작점·만들어 둔 길이·전체 길이를 반영한다(PC v0.10.2).
    func updateVodMeta(start: Double, media: Double, total: Double) {
        if abs(startOffset - start) > 0.005 { startOffset = start }
        if abs(mediaSpan - media) > 0.005 { mediaSpan = media }
        if abs(totalDuration - total) > 0.005 { totalDuration = total }
        // v0.3.10 — 시작점·전체 길이가 바뀌면 버퍼 구간(절대 시간)을 다시 계산한다.
        refreshBufferedRanges(player.currentItem)
    }

    /// PC 가 화면 송출로 돌아가면 HLS 재생을 멈춘다(직접 트는 파일은 건드리지 않는다).
    func stopHLS() {
        guard isHLS else { return }
        stop()
    }

    /// v0.3.10 · PC v0.10.8 (클로드 #851 규격 나) — `vod.mending` 반영.
    /// `true` 이면 PC 가 끊긴 영상을 다시 잇는 중이라 스톨 복구를 멈추고(끄지 않는다) 도는 표시만 보여 준다.
    /// `false` 로 바뀌고 새 hls 주소가 오면 `playHLS` 가 새 아이템을 열어 이어서 재생한다.
    func setMending(_ on: Bool) {
        guard mending != on else { return }
        mending = on
        if on {
            isLoading = true
            failedMessage = nil
            wantsPlayback = true
            stallRecoveryCount = 0
            lastProgressAt = Date()
            stalledNoticeAt = nil
        } else {
            lastProgressAt = Date()
            stalledNoticeAt = nil
            // 다시 잇기가 끝났다 — 새 hls 주소가 오면 playHLS 가 다시 isLoading=true 로 새 아이템을 연다.
            isLoading = false
        }
    }

    /// PC 파일을 `duckfile://` 자원 로더로 바로 재생한다.
    @discardableResult
    func playFile(source: FilePlaybackSource) -> Bool {
        let ext = source.fileExtension
        guard FileTypeMap.canPlayDirectly(ext) else { return false }
        stop()
        let loader = FileResourceLoader(source: source)
        let encoded = source.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "file.\(ext)"
        guard let url = URL(string: "duckfile://duckcast/\(encoded)") else { return false }
        var options: [String: Any] = [:]
        if let mime = FileTypeMap.mime(forExtension: ext) {
            options["AVURLAssetOutOfBandMIMETypeKey"] = mime
        }
        let asset = AVURLAsset(url: url, options: options.isEmpty ? nil : options)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        resourceLoader = loader
        currentSource = source
        stallRecoveryCount = 0
        let item = AVPlayerItem(asset: asset)
        start(item: item, title: source.name, hls: false, url: nil)
        return true
    }

    func stop() {
        retryWork?.cancel()
        retryWork = nil
        autoRetryCount = 0
        wantsPlayback = false
        // v0.3.12 빌드 20 — 영상이 끝나면 백그라운드 유지·임시 여유 시간도 함께 내려놓는다.
        backgroundKeepAlive = false
        endBackgroundTask()
        reachedEnd = false
        stallRecoveryCount = 0
        lastObservedTime = -1
        stalledNoticeAt = nil
        mending = false
        bufferedRanges = []
        lastEarlyEndRetryKey = ""
        player.pause()
        player.replaceCurrentItem(with: nil)
        detachObservers()
        resourceLoader?.cancelAll()
        resourceLoader = nil
        currentSource = nil
        hlsURL = nil
        isActive = false
        isHLS = false
        isPlaying = false
        isLoading = false
        failedMessage = nil
        title = ""
        currentTime = 0
        duration = 0
        playbackAhead = 0
        startOffset = 0
        mediaSpan = 0
        totalDuration = 0
        pendingStartSeek = nil
        videoSize = .zero
        // v0.3.11 — 영상이 끝나면 '지금 재생 중'에서 치운다.
        publishNowPlaying(force: true)
    }

    /// v0.3.8 — [새로고침]·[다시 연결] 때. 앱을 껐다 켠 것과 같게 AVPlayer 자체를 새로 만들고
    /// 남아 있는 아이템·AirPlay 경로·재시도 예약을 모두 버린다.
    func hardReset() {
        stop()
        removePlayerObservers()
        installPlayer()
        isExternalPlaybackActive = false
    }

    func togglePlay() {
        if player.timeControlStatus == .playing {
            wantsPlayback = false
            player.pause()
        } else {
            if player.currentItem == nil { return }
            if currentTime >= duration && duration > 0 {
                player.seek(to: .zero)
            }
            wantsPlayback = true
            lastProgressAt = Date()
            stalledNoticeAt = nil
            // v0.3.12 빌드 20 — 재생할 때만 영화 재생 오디오 세션을 잡는다.
            activatePlaybackAudioSession()
            player.play()
        }
        publishNowPlaying(force: true)
    }

    func seek(to seconds: Double) {
        guard player.currentItem != nil else { return }
        let target = max(0, min(seconds, max(0, displayDuration)))
        lastProgressAt = Date()
        stalledNoticeAt = nil
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    /// HLS 조각 안의 로컬 위치(0 = `vod.start`)로 옮긴다. 범위 확인은 부르는 쪽(DuckCastSession)이 한다.
    func seekLocal(to seconds: Double) {
        guard player.currentItem != nil else { return }
        let target = max(0, seconds)
        lastProgressAt = Date()
        stalledNoticeAt = nil
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// 새 조각이 준비되면 옮겨 갈 자리. 준비 전이면 readyToPlay 에서 실행한다.
    func seekWhenReady(to seconds: Double) {
        guard seconds > 0.05 else { return }
        if player.currentItem?.status == .readyToPlay {
            seekLocal(to: seconds)
        } else {
            pendingStartSeek = seconds
        }
    }
}
