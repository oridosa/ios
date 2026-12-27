import Foundation
import AVFoundation
import Combine
import UIKit

/// AVPlayer 로 바로 트는 영상 두 가지를 다룬다.
/// - PC 가 영상 링크를 재생 중일 때의 HLS(`/state.vod.hls`) — AVPlayer 가 원본 비율로, AirPlay 로 TV 출력.
/// - 파일 목록에서 고른 PC 파일 바로 재생(`duckfile://` + FileResourceLoader).
final class MediaPlayerController: NSObject, ObservableObject {
    let player = AVPlayer()

    @Published var isActive = false
    @Published var isHLS = false
    @Published var isPlaying = false
    @Published var title = ""
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var failedMessage: String?
    @Published var isLoading = false

    /// 지금 재생 위치에서 앞으로 받아 둔 양(초). `/state` 의 ahead 로 보낸다.
    private(set) var playbackAhead: Double = 0

    private var timeObserver: Any?
    private var timeControlObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var resourceLoader: FileResourceLoader?
    private var hlsURL: URL?
    private var currentSource: FilePlaybackSource?

    override init() {
        super.init()
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            let seconds = time.seconds
            if seconds.isFinite { self.currentTime = max(0, seconds) }
            if let item = self.player.currentItem {
                let total = item.duration.seconds
                if total.isFinite && total > 0 { self.duration = total }
            }
            self.playbackAhead = self.computeAhead()
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] player, _ in
            DispatchQueue.main.async {
                self?.isPlaying = player.timeControlStatus == .playing
            }
        }
    }

    deinit {
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
        }
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        statusObservation?.invalidate()
        timeControlObservation?.invalidate()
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
        self.title = title
        self.isActive = true
        self.isHLS = hls
        self.hlsURL = url
        self.failedMessage = nil
        self.isLoading = true
        self.currentTime = 0
        self.duration = 0
        self.playbackAhead = 0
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
                case .failed:
                    self.isLoading = false
                    self.failedMessage = item.error?.localizedDescription ?? "영상을 열지 못했어요."
                default:
                    break
                }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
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
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        start(item: item, title: title.isEmpty ? "PC 영상" : title, hls: true, url: url)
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
            options[AVURLAssetOutOfBandMIMETypeKey] = mime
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
        guard let item = player.currentItem else { return }
        let target = max(0, min(seconds, max(0, duration)))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }
}
