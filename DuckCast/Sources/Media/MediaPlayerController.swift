import Foundation
import AVFoundation
import Combine
import UIKit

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

    override init() {
        super.init()
        installPlayer()
    }

    deinit {
        retryWork?.cancel()
        removePlayerObservers()
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        statusObservation?.invalidate()
    }

    // MARK: - v0.3.8 — AVPlayer 만들기 · 관찰자

    /// 새 AVPlayer 를 만들고 주기 시계·상태 관찰자를 붙인다.
    private func installPlayer() {
        let next = AVPlayer()
        next.allowsExternalPlayback = true
        next.automaticallyWaitsToMinimizeStalling = true
        // 유선 외부 화면(USB-C HDMI)은 화면 스트림(StreamPlayer)이 따로 맡으므로,
        // AVPlayer 가 외부 화면 때문에 재생 방식을 바꾸지는 않게 둔다(AirPlay 영상 송출은 그대로 된다).
        next.usesExternalPlaybackWhileExternalScreenIsActive = false
        player = next
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = next.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            let seconds = time.seconds
            if seconds.isFinite { self.currentTime = max(0, seconds) }
            if let item = self.player.currentItem {
                let total = item.duration.seconds
                if total.isFinite && total > 0 { self.duration = total }
            }
            self.playbackAhead = self.computeAhead()
        }
        timeControlObservation = next.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] player, _ in
            DispatchQueue.main.async {
                self?.isPlaying = player.timeControlStatus == .playing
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
        statusObservation?.invalidate()
        statusObservation = nil
    }

    private func start(item: AVPlayerItem, title: String, hls: Bool, url: URL?) {
        detachObservers()
        retryWork?.cancel()
        retryWork = nil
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
        if !hls {
            // PC 화면 파일 바로 재생 — /state 의 vod 시작점·전체 길이는 쓰지 않는다.
            self.startOffset = 0
            self.mediaSpan = 0
            self.totalDuration = 0
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                               object: item, queue: .main) { [weak self] _ in
            self?.isPlaying = false
        }
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch item.status {
                case .readyToPlay:
                    self.isLoading = false
                    self.failedMessage = nil
                    self.autoRetryCount = 0
                    // v0.3.3 — 시크한 자리로 새 조각이 열리면 그 자리로 옮겨 간다.
                    if let pending = self.pendingStartSeek {
                        self.pendingStartSeek = nil
                        self.seekLocal(to: pending)
                    }
                case .failed:
                    self.handleItemFailed(item.error)
                default:
                    break
                }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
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
            start(item: item, title: name, hls: true, url: url)
            if resume > 0.5 { pendingStartSeek = resume }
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
    func playHLS(url: URL, title: String) {
        if isActive && isHLS && hlsURL == url {
            if !title.isEmpty { self.title = title }
            return
        }
        // 이전 파일 바로 재생 로더가 있으면 정리.
        resourceLoader?.cancelAll()
        resourceLoader = nil
        currentSource = nil
        autoRetryCount = 0
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        start(item: item, title: title.isEmpty ? "PC 영상" : title, hls: true, url: url)
    }

    /// v0.3.3 — `/state.vod` 의 시작점·만들어 둔 길이·전체 길이를 반영한다(PC v0.10.2).
    func updateVodMeta(start: Double, media: Double, total: Double) {
        if abs(startOffset - start) > 0.005 { startOffset = start }
        if abs(mediaSpan - media) > 0.005 { mediaSpan = media }
        if abs(totalDuration - total) > 0.005 { totalDuration = total }
    }

    /// PC 가 화면 송출로 돌아가면 HLS 재생을 멈춘다(직접 트는 파일은 건드리지 않는다).
    func stopHLS() {
        guard isHLS else { return }
        stop()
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
        let item = AVPlayerItem(asset: asset)
        start(item: item, title: source.name, hls: false, url: nil)
        return true
    }

    func stop() {
        retryWork?.cancel()
        retryWork = nil
        autoRetryCount = 0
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
            player.pause()
        } else {
            if player.currentItem == nil { return }
            if currentTime >= duration && duration > 0 {
                player.seek(to: .zero)
            }
            player.play()
        }
    }

    func seek(to seconds: Double) {
        guard player.currentItem != nil else { return }
        let target = max(0, min(seconds, max(0, displayDuration)))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    /// HLS 조각 안의 로컬 위치(0 = `vod.start`)로 옮긴다. 범위 확인은 부르는 쪽(DuckCastSession)이 한다.
    func seekLocal(to seconds: Double) {
        guard player.currentItem != nil else { return }
        let target = max(0, seconds)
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
