import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import QuartzCore
import UIKit

/// DuckCast H.264(fMP4) WebSocket 스트림을 iOS 네이티브 디코더로 재생한다.
///
/// - 영상: `AVSampleBufferDisplayLayer` — 동기화 시계(`AVSampleBufferRenderSynchronizer`)에 물려
///   각 프레임의 PTS에 맞춰 부드럽게 표시한다(DisplayImmediately로 건너뛰지 않는다).
/// - 소리: `AVSampleBufferAudioRenderer` — 같은 시계에 물려 영상과 함께 재생한다.
///   서버가 "PC 소리도 함께 보내기"를 켜 두면 같은 fMP4 안에 AAC 트랙이 함께 온다.
/// - 지터 버퍼(v0.3.2 — PC 인코더 20ms 조각 10분 시뮬레이션 #720 · 조작 중 반응 #730 반영):
///   · 조작 중(터치·패드·클릭·스크롤·키보드) 및 직후 1.0초는 목표 60ms 로 당겨 즉각 반응하게 한다.
///     조작을 시작할 때 시계를 앞으로 건너뛰어 버퍼를 직접 깎지 않는다(넘친 버퍼는 1.03배 추격으로만 줄임).
///   · v0.3.2 — 조작 중에만 목표+40ms 부터 1.03배로 따라잡아 버퍼를 ~100ms 로 당긴다(체감 지연 ~89ms, 클로드 #730).
///     감상 중(조작이 멈춘 뒤)에는 목표+150ms 부터 따라잡는다.
///   · 조작이 멈추면 천천히 120ms 감상 모드로 돌아간다(80ms 바닥이 주기적으로 다시 말라 끊기던 것을 고침).
///   · 버퍼가 마르면 목표를 50ms 씩 올리고(최대 400ms), 3분(180초) 동안 안 마르면 25ms 씩 완만하게 내린다.
///   · lowWater 는 8ms — 버퍼가 20ms 아래로 내려가면 시계를 세우기 전에 0.97배로 늦춰 부드럽게 채운다.
///   · 목표+0.15초를 넘으면 시계를 1.03배로 살짝 빨리 돌려 따라잡고, 목표+0.5초를 넘을 때만 건너뛴다.
///   · v0.3.3 — 장시간 시청: 소리 렌더러가 시스템에 의해 자동으로 비워지면(flushed automatically) 바로 복구하고,
///     오디오 세션 중단·출력 경로 변경 때도 소리를 새로 채운다. PC 영상(media)을 AVPlayer 로 보는 동안은
///     실시간 소리를 음소거해 PC 소리가 겹치지 않게 한다. 소켓 재연결에서도 다듬은 목표 버퍼를 유지한다.
final class StreamPlayer {
    let displayLayer = AVSampleBufferDisplayLayer()

    private let audioRenderer = AVSampleBufferAudioRenderer()
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private let renderQueue = DispatchQueue(label: "duckcast.render", qos: .userInteractive)
    private let parser = FragmentedMP4Parser()

    private enum PlaybackState {
        case idle      // 초기화 조각을 받고 버퍼가 목표만큼 찰 때까지 기다리는 중
        case playing   // 시계(rate 1.0)가 돌고 있음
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

    /// 감상 모드(조작이 멈춘 뒤)의 기본 버퍼 목표 — v0.3.1: 80ms 바닥은 60초마다 다시 말라 끊겨서 120ms 로 둔다.
    private let minTargetBufferUS: Int64 = 120_000
    private let maxTargetBufferUS: Int64 = 400_000
    private let targetStepUS: Int64 = 50_000
    /// 버퍼가 마른 뒤 목표를 다시 내리는 한 걸음(더 완만하게)과, 안 마른 채 지나야 하는 조용한 시간.
    private let recoverStepUS: Int64 = 25_000
    private let recoverSeconds: TimeInterval = 180.0
    /// 조작 중·직후 1초 동안의 저지연 목표 — #720 시뮬레이션에서 40ms 는 멈춤이 잦아 60ms 로 올렸다.
    private let interactiveTargetUS: Int64 = 60_000
    /// 시계를 세우는 바닥선 — 40ms 엔 40ms 마다 멈췄다. 8ms 까지 참고 그 전에 0.97배로 늦춘다.
    private let lowWaterUS: Int64 = 8_000
    /// 목표보다 이만큼 밀리면 시계를 1.03배로 살짝 빨리 돌려 따라잡는다(감상 중).
    private let rateUpLeadUS: Int64 = 150_000
    /// v0.3.2 (클로드 #730) — 조작 중에만 목표+40ms 부터 1.03배로 따라잡는다.
    /// 감상 바닥 120ms 에 머물던 버퍼를 ~100ms 로 당겨 조작할 때 화면 늦음을 체감 89ms 수준으로 줄인다.
    /// (와이파이가 나쁘면 1분에 한 번쯤 멈출 수 있다.) 감상 중에는 rateUpLeadUS(150ms) 부터 따라잡는다.
    private let interactiveLeadUS: Int64 = 40_000
    private let rateUp: Float = 1.03
    /// 버퍼가 lowWater 에 가까워지면(20ms 아래) 시계를 세우기 전에 0.97배로 부드럽게 늦춰 채운다.
    private let easeRate: Float = 0.97
    private let easeThresholdUS: Int64 = 20_000
    /// 목표보다 이만큼 밀렸을 때만 건너뛴다.
    private let maxLeadUS: Int64 = 500_000
    private let interactionHoldSeconds: TimeInterval = 1.0

    /// 감상 모드 목표(버퍼가 말라 올라갔다가 3분씩 조용하면 25ms 씩 내려온다 — 바닥 120ms).
    private var steadyTargetUS: Int64 = 120_000
    /// 화면에 쓰는 목표 — 조작이 끝나면 steadyTargetUS 까지 천천히 올라간다.
    private var currentTargetUS: Int64 = 120_000
    private var interactiveUntil: TimeInterval = 0
    private var wasInteractive = false
    private var currentRate: Float = 1.0
    /// v0.3.3 — 우리가 시계 배율(1.03·0.97 등)을 바꾼 시각. 시스템 자동 flush 가 이 때문인지 가른다.
    private var lastRateChangeAt: TimeInterval = 0
    private var lastUnderrunAt: TimeInterval = CACurrentMediaTime()
    /// 지금 시계와 버퍼 끝 사이(초). PC 자동 화질에 ahead 로 보낸다.
    private var aheadUS: Int64 = 0

    /// 버퍼가 마를 때마다 +1 (연결 뒤 누적). 연결 정보 카드의 '멈춤 N회'.
    private(set) var underrunCount: Int = 0
    /// 지금 목표 버퍼(ms). 연결 정보 카드의 '목표 Mms'.
    private(set) var currentTargetMS: Int = 0
    /// (멈춤 횟수, 목표 ms) 가 바뀔 때마다 메인 스레드로 알려 준다.
    var onBufferStats: ((Int, Int) -> Void)?
    private var publishedUnderruns = -1
    private var publishedTargetMS = -1

    var aheadSeconds: Double {
        max(0, Double(aheadUS) / 1_000_000.0)
    }

    private var checkTimer: DispatchSourceTimer?
    /// v0.3.3 — 시스템이 소리 렌더러를 자동으로 비우는 알림(AVSampleBufferAudioRendererWasFlushedAutomatically).
    private var audioFlushedObserver: NSObjectProtocol?
    /// 사용자가 켠 음소거와, PC 영상 재생 중 자동으로 거는 음소거를 따로 둔다.
    private var userMuted = false
    private var mediaMuted = false

    private(set) var hasAudioTrack = false

    var onVideoSize: ((CGSize) -> Void)?
    var onAudioChange: ((Bool) -> Void)?
    var onEvent: ((String) -> Void)?

    init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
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

    /// 사용자가 화면을 만지거나 조종 명령을 보냈을 때 부른다.
    /// 지금부터 1.0초 동안은 버퍼 목표를 초저지연(40ms)으로 당겨 즉각 반응하게 한다.
    func noteInteraction() {
        renderQueue.async { [weak self] in
            guard let self = self else { return }
            let now = CACurrentMediaTime()
            self.interactiveUntil = max(self.interactiveUntil, now + self.interactionHoldSeconds)
            if !self.wasInteractive {
                self.wasInteractive = true
                self.pullToInteractiveTarget()
            }
        }
    }

    /// 조작이 시작될 때 — 목표를 60ms 로 당긴다.
    /// v0.3.1 (#720 시뮬레이션): 시계를 앞으로 건너뛰어 버퍼를 직접 깎지 않는다(그게 잦은 멈춤의 원인이었다).
    /// 넘치는 버퍼는 재생 중의 1.03배 추격으로만 줄여 부드럽게 따라간다.
    private func pullToInteractiveTarget() {
        currentTargetUS = interactiveTargetUS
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
        // 소켓 재연결·화질 변경에서도 그동안 다듬은 목표 버퍼(steadyTargetUS)를 유지한다.
        resetStreamState(keepTarget: true)

        let size = parser.videoSize
        let hasAudio = parser.hasAudio
        let audioChanged = hasAudio != hasAudioTrack
        if audioChanged {
            hasAudioTrack = hasAudio
        }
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
        resetStreamState(keepTarget: true)
        if hasAudioTrack {
            hasAudioTrack = false
            DispatchQueue.main.async { [weak self] in self?.onAudioChange?(false) }
        }
    }

    /// 스트림 상태·버퍼·시계를 모두 처음으로 되돌린다(renderQueue 위).
    /// `keepTarget` — 소켓이 새로 붙을 때(0x03·init)는 장시간 다듬은 목표 버퍼를 그대로 둔다.
    private func resetStreamState(keepTarget: Bool = false) {
        stopPollingLocked()
        playbackState = .idle
        waitingForKeyframe = true
        originUS = nil
        firstPTSUS = nil
        maxEndUS = 0
        aheadUS = 0
        if keepTarget {
            steadyTargetUS = min(maxTargetBufferUS, max(minTargetBufferUS, steadyTargetUS))
            currentTargetUS = steadyTargetUS
        } else {
            steadyTargetUS = minTargetBufferUS
            currentTargetUS = minTargetBufferUS
        }
        currentRate = 0.0
        wasInteractive = CACurrentMediaTime() < interactiveUntil
        lastUnderrunAt = CACurrentMediaTime()
        videoQueue.removeAll()
        audioQueue.removeAll()
        displayLayer.flush()
        audioRenderer.flush()
        changeRate(0.0, time: .zero)
    }

    private func resetLocked() {
        parser.reset()
        underrunCount = 0
        resetStreamState()
        if hasAudioTrack {
            hasAudioTrack = false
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
        checkPlayback()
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
        timer.schedule(deadline: .now() + .milliseconds(25),
                       repeating: .milliseconds(25),
                       leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            self?.checkPlayback()
        }
        timer.resume()
        checkTimer = timer
    }


    /// v0.3.3 — 시계 배율을 바꾼다. AVSampleBufferAudioRenderer 는 배율 변경 때도 소리를 자동으로 비울 수 있어 시각을 남긴다.
    private func changeRate(_ rate: Float, time: CMTime) {
        lastRateChangeAt = CACurrentMediaTime()
        synchronizer.setRate(rate, time: time)
    }

    /// 시계의 지금 시각(마이크로초). 시계가 멈춰 있으면 멈춘 시각을 돌려준다.
    private func clockUS() -> Int64 {
        let seconds = CMTimeGetSeconds(synchronizer.currentTime())
        guard seconds.isFinite else { return 0 }
        return Int64((seconds * 1_000_000).rounded())
    }

    private func checkPlayback() {
        guard let firstPTS = firstPTSUS else { return }
        let now = CACurrentMediaTime()
        let interactive = now < interactiveUntil

        // 목표 정하기 — 조작 중이면 40ms 로 확 당기고, 아니면 감상 목표까지 천천히 올린다.
        let target: Int64
        if interactive {
            currentTargetUS = interactiveTargetUS
            target = interactiveTargetUS
        } else {
            wasInteractive = false
            if currentTargetUS < steadyTargetUS {
                currentTargetUS = min(steadyTargetUS, currentTargetUS + 4_000)
            } else if currentTargetUS > steadyTargetUS {
                currentTargetUS = steadyTargetUS
            }
            target = currentTargetUS
        }

        // 3분(180초) 동안 버퍼가 안 마르면 목표를 25ms 씩 완만하게 내린다(바닥 120ms).
        if now - lastUnderrunAt >= recoverSeconds {
            if steadyTargetUS > minTargetBufferUS {
                steadyTargetUS = max(minTargetBufferUS, steadyTargetUS - recoverStepUS)
            }
            lastUnderrunAt = now
        }

        // v0.3.1 — lowWater 는 늘 8ms, 그 전에 20ms 아래로 내려가면 0.97배로 늦춰 채운다.
        let lowWater = lowWaterUS
        let easeThreshold = max(easeThresholdUS, lowWater)

        publishBufferStats(targetUS: target)

        // 소리 렌더러가 망가졌으면 여기서 바로 되살린다(콜백이 언제 올지 기다리지 않는다).
        recoverAudioIfNeeded()

        switch playbackState {
        case .idle:
            // 첫 샘플이 온 뒤 목표만큼 버퍼가 모이면 첫 PTS 시각에서 시계를 출발시킨다.
            aheadUS = max(0, maxEndUS - firstPTS)
            if maxEndUS - firstPTS >= target {
                playbackState = .playing
                changeRate(1.0, time: CMTime(value: firstPTS, timescale: 1_000_000))
                currentRate = 1.0
            }
        case .playing:
            let clock = clockUS()
            let ahead = maxEndUS - clock
            aheadUS = max(0, ahead)
            if ahead < lowWater {
                // 버퍼가 말기 전에 시계를 세운다. 시계가 미디어 끝을 넘어서 있으면 끝보다 앞쪽에 다시 세운다.
                let pauseAt = clock <= maxEndUS ? clock : max(0, maxEndUS - lowWater)
                playbackState = .buffering
                changeRate(0.0, time: CMTime(value: pauseAt, timescale: 1_000_000))
                currentRate = 0.0
                underrunCount += 1
                steadyTargetUS = min(maxTargetBufferUS, steadyTargetUS + targetStepUS)
                lastUnderrunAt = now
            } else if ahead > target + maxLeadUS {
                // 목표+0.5초 이상 밀렸을 때만 시계를 최신 쪽으로 앞당겨 건너뛴다.
                let newTime = maxEndUS - target
                if newTime > clock {
                    changeRate(1.0, time: CMTime(value: newTime, timescale: 1_000_000))
                    currentRate = 1.0
                }
            } else if currentRate == easeRate {
                // 감속 중 — 목표만큼 다시 찼으면 1.0배로 돌아온다(찼을 때까지는 0.97배 유지).
                if ahead >= target {
                    changeRate(1.0, time: synchronizer.currentTime())
                    currentRate = 1.0
                }
            } else if ahead < easeThreshold {
                // 시계를 0으로 세우기 전에 0.97배로 천천히 — 버퍼가 자연스럽게 차오른다.
                changeRate(easeRate, time: synchronizer.currentTime())
                currentRate = easeRate
            } else if ahead > target + (interactive ? interactiveLeadUS : rateUpLeadUS) {
                // 목표를 넘으면 1.03배로 살짝 빨리 돌려 끊김 없이 따라잡는다.
                // v0.3.2 — 조작 중에는 목표+40ms 부터(#730), 감상 중에는 목표+150ms 부터 따라잡는다.
                if currentRate != rateUp {
                    changeRate(rateUp, time: synchronizer.currentTime())
                    currentRate = rateUp
                }
            } else if currentRate != 1.0 {
                changeRate(1.0, time: synchronizer.currentTime())
                currentRate = 1.0
            }
        case .buffering:
            // 시계를 세운 시각(clockUS)부터 목표만큼 다시 모이면 재개한다.
            let clock = clockUS()
            aheadUS = max(0, maxEndUS - clock)
            if maxEndUS - clock >= target {
                playbackState = .playing
                changeRate(1.0, time: CMTime(value: clock, timescale: 1_000_000))
                currentRate = 1.0
            }
        }
    }

    /// 연결 정보 카드에 보여 줄 (멈춤 횟수, 목표 ms) 를 바뀔 때만 메인 스레드로 보낸다.
    private func publishBufferStats(targetUS: Int64) {
        let targetMS = Int((targetUS + 500) / 1000)   // 반올림한 ms
        if targetMS != currentTargetMS { currentTargetMS = targetMS }
        let underruns = underrunCount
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
    /// (큐가 빌 때마다 `stopRequestingMediaData()`를 반복 호출하지 않는다.)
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
        while displayLayer.isReadyForMoreMediaData, !videoQueue.isEmpty {
            let buffer = videoQueue.removeFirst()
            displayLayer.enqueue(buffer)
            if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
                recoverVideo()
                break
            }
        }
    }

    /// 디코더가 망가졌을 때: 비우고 다음 키프레임부터 다시 받는다.
    /// v0.3.1 — 재생 중 망가졌으면 목표를 25ms 올리고 조용한 시간을 다시 센다(자주 망가지면 여유분을 둔다).
    private func recoverVideo() {
        if videoPolling {
            videoPolling = false
            displayLayer.stopRequestingMediaData()
        }
        displayLayer.flush()
        videoQueue.removeAll()
        waitingForKeyframe = true
        if playbackState == .playing {
            steadyTargetUS = min(maxTargetBufferUS, steadyTargetUS + recoverStepUS)
            lastUnderrunAt = CACurrentMediaTime()
        }
    }

    /// 소리 렌더러가 망가졌을 때: 비우고 다음 소리부터 다시 받는다(영상 시계는 그대로).
    /// `flush()` 뒤에는 렌더러가 다시 준비되므로 요청 상태를 꺼 두고 다음 샘플이 오면 pumpAudio 가 다시 건다.
    private func recoverAudioIfNeeded() {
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
            guard let self = self else { return }
            if self.audioPolling {
                self.audioPolling = false
                self.audioRenderer.stopRequestingMediaData()
            }
            self.audioRenderer.flush()
            self.audioQueue.removeAll()
            if self.playbackState == .playing {
                self.steadyTargetUS = min(self.maxTargetBufferUS, self.steadyTargetUS + self.recoverStepUS)
                self.lastUnderrunAt = CACurrentMediaTime()
            }
        }
    }

    /// v0.3.3 — 시스템이 소리 렌더러를 자동으로 비웠을 때(AVSampleBufferAudioRendererWasFlushedAutomatically).
    /// 이미 비워졌으니 우리가 들고 있던 옛 소리만 버리고, 다음 샘플부터 다시 채운다.
    private func handleAudioFlushed() {
        if audioPolling {
            audioPolling = false
            audioRenderer.stopRequestingMediaData()
        }
        audioQueue.removeAll()
        audioRenderer.flush()
        // 우리가 시계 배율을 바꿔서 생긴 flush(1.0↔1.03·0.97)는 흔한 일이라 목표를 올리지 않는다.
        // 전화·경로 변경처럼 바깥 이유로 비워졌을 때만 여유를 조금 늘린다.
        if playbackState == .playing, CACurrentMediaTime() - lastRateChangeAt > 0.6 {
            steadyTargetUS = min(maxTargetBufferUS, steadyTargetUS + recoverStepUS)
            lastUnderrunAt = CACurrentMediaTime()
        }
    }

    private func pumpAudio() {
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
}
