import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import UIKit

/// DuckCast H.264(fMP4) WebSocket 스트림을 iOS 네이티브 디코더로 재생한다.
///
/// - 영상: `AVSampleBufferDisplayLayer` (H.264 하드웨어 디코딩, DisplayImmediately 로 저지연)
/// - 소리: `AVSampleBufferAudioRenderer` + `AVSampleBufferRenderSynchronizer`
///   (서버가 "PC 소리도 함께 보내기"를 켜 두면 같은 fMP4 안에 AAC 트랙이 함께 온다)
final class StreamPlayer {
    let displayLayer = AVSampleBufferDisplayLayer()

    private let audioRenderer = AVSampleBufferAudioRenderer()
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private let renderQueue = DispatchQueue(label: "duckcast.render", qos: .userInteractive)
    private let parser = FragmentedMP4Parser()

    private var videoQueue: [CMSampleBuffer] = []
    private var audioQueue: [CMSampleBuffer] = []
    private var videoPolling = false
    private var audioPolling = false
    private var waitingForKeyframe = true
    private var originUS: Int64?
    private var audioStarted = false

    private(set) var hasAudioTrack = false

    var onVideoSize: ((CGSize) -> Void)?
    var onAudioChange: ((Bool) -> Void)?
    var onEvent: ((String) -> Void)?

    init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        synchronizer.addRenderer(audioRenderer)
    }

    // MARK: - 밖으로 여는 조작

    func setVideoGravity(fill: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.displayLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        }
    }

    func setMuted(_ muted: Bool) {
        renderQueue.async { [weak self] in
            self?.audioRenderer.isMuted = muted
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
        waitingForKeyframe = true
        originUS = nil
        videoQueue.removeAll()
        audioQueue.removeAll()
        displayLayer.flush()
        audioRenderer.flush()
        audioStarted = false
        _ = synchronizer.setRate(0.0, time: .zero)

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
        waitingForKeyframe = true
        originUS = nil
        videoQueue.removeAll()
        audioQueue.removeAll()
        displayLayer.flush()
        audioRenderer.flush()
        audioStarted = false
        _ = synchronizer.setRate(0.0, time: .zero)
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
                    markDisplayImmediately(buffer)
                    videoQueue.append(buffer)
                }
            } else {
                if let buffer = makeSampleBuffer(sample: sample, ptsUS: pts, dtsUS: dts) {
                    audioQueue.append(buffer)
                }
            }
        }

        if !videoQueue.isEmpty {
            scheduleVideoDrain()
        }
        if !audioQueue.isEmpty {
            if !audioStarted {
                audioStarted = true
                _ = synchronizer.setRate(1.0, time: .zero)
            }
            scheduleAudioDrain()
        }
    }

    private func resetLocked() {
        waitingForKeyframe = true
        originUS = nil
        videoQueue.removeAll()
        audioQueue.removeAll()
        displayLayer.flush()
        audioRenderer.flush()
        audioStarted = false
        _ = synchronizer.setRate(0.0, time: .zero)
        parser.reset()
        if hasAudioTrack {
            hasAudioTrack = false
            DispatchQueue.main.async { [weak self] in self?.onAudioChange?(false) }
        }
    }

    // MARK: - 재생 큐

    private func scheduleVideoDrain() {
        if videoPolling { return }
        videoPolling = true
        displayLayer.requestMediaDataWhenReady(on: renderQueue) { [weak self] in
            guard let self = self else { return }
            if self.displayLayer.status == .failed || self.displayLayer.requiresFlushToResumeDecoding {
                self.displayLayer.flush()
                self.videoQueue.removeAll()
                self.waitingForKeyframe = true
            }
            while self.displayLayer.isReadyForMoreMediaData, !self.videoQueue.isEmpty {
                let buffer = self.videoQueue.removeFirst()
                self.displayLayer.enqueue(buffer)
                if self.displayLayer.status == .failed || self.displayLayer.requiresFlushToResumeDecoding {
                    self.displayLayer.flush()
                    self.videoQueue.removeAll()
                    self.waitingForKeyframe = true
                    break
                }
            }
            if self.videoQueue.isEmpty {
                self.videoPolling = false
                self.displayLayer.stopRequestingMediaData()
            }
        }
    }

    private func scheduleAudioDrain() {
        if audioPolling { return }
        audioPolling = true
        audioRenderer.requestMediaDataWhenReady(on: renderQueue) { [weak self] in
            guard let self = self else { return }
            if self.audioRenderer.status == .failed {
                self.audioRenderer.flush()
                self.audioQueue.removeAll()
            }
            while self.audioRenderer.isReadyForMoreMediaData, !self.audioQueue.isEmpty {
                let buffer = self.audioQueue.removeFirst()
                self.audioRenderer.enqueue(buffer)
            }
            if self.audioQueue.isEmpty {
                self.audioPolling = false
                self.audioRenderer.stopRequestingMediaData()
            }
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
