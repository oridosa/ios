import Foundation
import AVFoundation
import CoreMedia

/// DuckCast `/ws?fmt=h264` 가 보내는 fMP4(ftyp+moov 초기화 조각, moof+mdat 미디어 조각)를
/// CMSampleBuffer 로 만들 수 있게 나눠 주는 최소 파서.
final class FragmentedMP4Parser {

    struct Track {
        let id: UInt32
        let timescale: UInt32
        let isVideo: Bool
        let format: CMFormatDescription
        let nalLengthSize: Int
        let width: Int
        let height: Int
    }

    struct Sample {
        let isVideo: Bool
        let format: CMFormatDescription
        let data: [UInt8]
        let dtsUS: Int64
        let ptsUS: Int64
        let durationUS: Int64
        let isKeyframe: Bool
    }

    private struct Trex {
        let sampleDescriptionIndex: UInt32
        let duration: UInt32
        let size: UInt32
        let flags: UInt32
    }

    private struct Box {
        let type: String
        let start: Int
        let payload: Int
        let end: Int
    }

    private(set) var videoTrack: Track?
    private(set) var audioTrack: Track?
    private(set) var videoSize: CGSize = .zero
    private var trexById: [UInt32: Trex] = [:]

    var hasAudio: Bool { audioTrack != nil }

    func reset() {
        videoTrack = nil
        audioTrack = nil
        videoSize = .zero
        trexById.removeAll()
    }

    // MARK: - 초기화 조각(ftyp + moov)

    @discardableResult
    func parseInit(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        trexById.removeAll()
        var video: Track?
        var audio: Track?

        for box in childBoxes(bytes, 0, bytes.count) where box.type == "moov" {
            for child in childBoxes(bytes, box.payload, box.end) {
                switch child.type {
                case "trak":
                    if let track = parseTrak(bytes, child) {
                        if track.isVideo {
                            video = track
                        } else {
                            audio = track
                        }
                    }
                case "mvex":
                    for mvexChild in childBoxes(bytes, child.payload, child.end) where mvexChild.type == "trex" {
                        let p = mvexChild.payload
                        guard p + 24 <= mvexChild.end else { continue }
                        let id = readU32(bytes, p + 4)
                        trexById[id] = Trex(
                            sampleDescriptionIndex: readU32(bytes, p + 8),
                            duration: readU32(bytes, p + 12),
                            size: readU32(bytes, p + 16),
                            flags: readU32(bytes, p + 20)
                        )
                    }
                default:
                    break
                }
            }
        }

        guard let video = video else {
            videoTrack = nil
            audioTrack = nil
            videoSize = .zero
            return false
        }
        videoTrack = video
        audioTrack = audio
        if video.width > 0 && video.height > 0 {
            videoSize = CGSize(width: video.width, height: video.height)
        } else {
            videoSize = CMVideoFormatDescriptionGetDimensions(video.format).cgSize
        }
        return true
    }

    private func parseTrak(_ bytes: [UInt8], _ trak: Box) -> Track? {
        var trackID: UInt32 = 0
        var timescale: UInt32 = 0
        var handler = ""
        var stsdBox: Box?
        var tkhdWidth = 0
        var tkhdHeight = 0

        for child in childBoxes(bytes, trak.payload, trak.end) {
            if child.type == "tkhd" {
                guard child.payload + 4 <= child.end else { continue }
                let version = bytes[child.payload]
                trackID = version == 1 ? readU32(bytes, child.payload + 20) : readU32(bytes, child.payload + 12)
                if child.end - 8 >= child.payload {
                    tkhdWidth = Int(readU32(bytes, child.end - 8) >> 16)
                    tkhdHeight = Int(readU32(bytes, child.end - 4) >> 16)
                }
            } else if child.type == "mdia" {
                for mdiaChild in childBoxes(bytes, child.payload, child.end) {
                    if mdiaChild.type == "mdhd" {
                        guard mdiaChild.payload + 4 <= mdiaChild.end else { continue }
                        let version = bytes[mdiaChild.payload]
                        timescale = version == 1 ? readU32(bytes, mdiaChild.payload + 20) : readU32(bytes, mdiaChild.payload + 12)
                    } else if mdiaChild.type == "hdlr" {
                        handler = fourCC(bytes, mdiaChild.payload + 8)
                    } else if mdiaChild.type == "minf" {
                        for minfChild in childBoxes(bytes, mdiaChild.payload, mdiaChild.end) where minfChild.type == "stbl" {
                            for stblChild in childBoxes(bytes, minfChild.payload, minfChild.end) where stblChild.type == "stsd" {
                                stsdBox = stblChild
                            }
                        }
                    }
                }
            }
        }

        guard trackID != 0, timescale != 0, let stsd = stsdBox else { return nil }

        if handler == "vide" {
            return parseVideoStsd(bytes, stsd, trackID: trackID, timescale: timescale, tkhdWidth: tkhdWidth, tkhdHeight: tkhdHeight)
        }
        if handler == "soun" {
            return parseAudioStsd(bytes, stsd, trackID: trackID, timescale: timescale)
        }
        return nil
    }

    private func parseVideoStsd(_ bytes: [UInt8], _ stsd: Box, trackID: UInt32, timescale: UInt32,
                                tkhdWidth: Int, tkhdHeight: Int) -> Track? {
        let entryCount = Int(readU32(bytes, stsd.payload + 4))
        var offset = stsd.payload + 8
        for _ in 0..<max(1, entryCount) {
            guard offset + 8 <= stsd.end else { break }
            let size = Int(readU32(bytes, offset))
            guard size >= 8, offset + size <= stsd.end else { break }
            let entryEnd = offset + size
            let payload = offset + 8
            let width = Int(readU16(bytes, payload + 24))
            let height = Int(readU16(bytes, payload + 26))
            let boxStart = payload + 78
            if boxStart < entryEnd {
                for child in childBoxes(bytes, boxStart, entryEnd) where child.type == "avcC" {
                    let config = Array(bytes[child.payload..<child.end])
                    if let made = makeVideoFormat(avcC: config) {
                        return Track(id: trackID, timescale: timescale, isVideo: true,
                                     format: made.format, nalLengthSize: made.nalLengthSize,
                                     width: width > 0 ? width : tkhdWidth,
                                     height: height > 0 ? height : tkhdHeight)
                    }
                }
            }
            offset = entryEnd
        }
        return nil
    }

    private func parseAudioStsd(_ bytes: [UInt8], _ stsd: Box, trackID: UInt32, timescale: UInt32) -> Track? {
        let entryCount = Int(readU32(bytes, stsd.payload + 4))
        var offset = stsd.payload + 8
        for _ in 0..<max(1, entryCount) {
            guard offset + 8 <= stsd.end else { break }
            let size = Int(readU32(bytes, offset))
            guard size >= 8, offset + size <= stsd.end else { break }
            let entryEnd = offset + size
            let payload = offset + 8
            let channels = Int(readU16(bytes, payload + 16))
            let sampleRate = Int(readU32(bytes, payload + 24) >> 16)
            let boxStart = payload + 28
            if boxStart < entryEnd {
                for child in childBoxes(bytes, boxStart, entryEnd) where child.type == "esds" {
                    if let config = findAudioSpecificConfig(bytes, from: child.payload + 4, to: child.end),
                       let format = makeAudioFormat(config: config,
                                                    channels: channels > 0 ? channels : 2,
                                                    sampleRate: sampleRate > 0 ? sampleRate : 48000) {
                        return Track(id: trackID, timescale: timescale, isVideo: false,
                                     format: format, nalLengthSize: 4, width: 0, height: 0)
                    }
                }
            }
            offset = entryEnd
        }
        return nil
    }

    // MARK: - avcC / esds → CMFormatDescription

    private func makeVideoFormat(avcC: [UInt8]) -> (format: CMFormatDescription, nalLengthSize: Int)? {
        guard avcC.count >= 7 else { return nil }
        let nalLengthSize = Int(avcC[4] & 0x03) + 1
        let numSPS = Int(avcC[5] & 0x1F)
        var offset = 6
        var sets: [[UInt8]] = []

        for _ in 0..<numSPS {
            guard offset + 2 <= avcC.count else { return nil }
            let length = (Int(avcC[offset]) << 8) | Int(avcC[offset + 1])
            offset += 2
            guard length > 0, offset + length <= avcC.count else { return nil }
            sets.append(Array(avcC[offset..<(offset + length)]))
            offset += length
        }
        guard offset < avcC.count else { return nil }
        let numPPS = Int(avcC[offset])
        offset += 1
        for _ in 0..<numPPS {
            guard offset + 2 <= avcC.count else { return nil }
            let length = (Int(avcC[offset]) << 8) | Int(avcC[offset + 1])
            offset += 2
            guard length > 0, offset + length <= avcC.count else { return nil }
            sets.append(Array(avcC[offset..<(offset + length)]))
            offset += length
        }
        guard !sets.isEmpty else { return nil }

        let total = sets.reduce(0) { $0 + $1.count }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: total)
        defer { buffer.deallocate() }
        var pointers: [UnsafePointer<UInt8>] = []
        var sizes: [Int] = []
        var cursor = 0
        for set in sets {
            for (index, byte) in set.enumerated() {
                buffer[cursor + index] = byte
            }
            pointers.append(UnsafePointer<UInt8>(buffer + cursor))
            sizes.append(set.count)
            cursor += set.count
        }
        var format: CMFormatDescription?
        let status = pointers.withUnsafeBufferPointer { pointerList -> OSStatus in
            sizes.withUnsafeBufferPointer { sizeList -> OSStatus in
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: pointerList.count,
                    parameterSetPointers: pointerList.baseAddress!,
                    parameterSetSizes: sizeList.baseAddress!,
                    nalUnitHeaderLength: Int32(nalLengthSize),
                    formatDescriptionOut: &format
                )
            }
        }
        guard status == noErr, let result = format else { return nil }
        return (result, nalLengthSize)
    }

    private func makeAudioFormat(config: [UInt8], channels: Int, sampleRate: Int) -> CMFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate),
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        let status: OSStatus = config.withUnsafeBufferPointer { buffer -> OSStatus in
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &asbd,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: config.count,
                magicCookie: buffer.baseAddress,
                extensions: nil,
                formatDescriptionOut: &format
            )
        }
        guard status == noErr else { return nil }
        return format
    }

    private func findAudioSpecificConfig(_ bytes: [UInt8], from: Int, to: Int) -> [UInt8]? {
        var offset = from
        while offset + 2 <= to {
            let tag = bytes[offset]
            offset += 1
            guard let length = readDescriptorLength(bytes, &offset, limit: to), length >= 0, offset + length <= to else {
                return nil
            }
            let body = offset
            let bodyEnd = offset + length
            if tag == 0x05 {
                return Array(bytes[body..<bodyEnd])
            }
            if tag == 0x03 {
                if body + 3 <= bodyEnd {
                    let flags = bytes[body + 2]
                    var p = body + 3
                    if flags & 0x80 != 0 { p += 2 }
                    if flags & 0x40 != 0 {
                        if p < bodyEnd { p += 1 + Int(bytes[p]) }
                    }
                    if flags & 0x20 != 0 { p += 2 }
                    if p < bodyEnd, let config = findAudioSpecificConfig(bytes, from: p, to: bodyEnd) {
                        return config
                    }
                }
            }
            if tag == 0x04 {
                let p = body + 13
                if p < bodyEnd, let config = findAudioSpecificConfig(bytes, from: p, to: bodyEnd) {
                    return config
                }
            }
            offset = bodyEnd
        }
        return nil
    }

    private func readDescriptorLength(_ bytes: [UInt8], _ offset: inout Int, limit: Int) -> Int? {
        var length = 0
        var count = 0
        while offset < limit && count < 4 {
            let byte = bytes[offset]
            offset += 1
            count += 1
            length = (length << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                return length
            }
        }
        return count > 0 ? length : nil
    }

    // MARK: - 미디어 조각(moof + mdat)

    func parseMedia(_ data: Data) -> [Sample] {
        let bytes = [UInt8](data)
        let top = childBoxes(bytes, 0, bytes.count)
        guard let moof = top.first(where: { $0.type == "moof" }) else { return [] }
        let mdat = top.first(where: { $0.type == "mdat" })
        let mdatPayload = mdat?.payload ?? moof.end

        var samples: [Sample] = []
        for traf in childBoxes(bytes, moof.payload, moof.end) where traf.type == "traf" {
            parseTraf(bytes, traf, moofStart: moof.start, mdatPayload: mdatPayload, into: &samples)
        }
        return samples
    }

    private func parseTraf(_ bytes: [UInt8], _ traf: Box, moofStart: Int, mdatPayload: Int,
                           into samples: inout [Sample]) {
        var trackID: UInt32 = 0
        var tfhdFlags: UInt32 = 0
        var baseDataOffset: Int?
        var defaultDuration: UInt32 = 0
        var defaultSize: UInt32 = 0
        var defaultFlags: UInt32 = 0
        var baseDecodeTime: UInt64 = 0
        var trunBox: Box?

        for child in childBoxes(bytes, traf.payload, traf.end) {
            switch child.type {
            case "tfhd":
                guard child.payload + 8 <= child.end else { continue }
                let full = readU32(bytes, child.payload)
                tfhdFlags = full & 0x00FF_FFFF
                trackID = readU32(bytes, child.payload + 4)
                var p = child.payload + 8
                if tfhdFlags & 0x000001 != 0 {
                    let value = readU64(bytes, p)
                    p += 8
                    if value <= UInt64(Int.max) { baseDataOffset = Int(value) }
                }
                if tfhdFlags & 0x000002 != 0 { p += 4 }
                if tfhdFlags & 0x000008 != 0 { defaultDuration = readU32(bytes, p); p += 4 }
                if tfhdFlags & 0x000010 != 0 { defaultSize = readU32(bytes, p); p += 4 }
                if tfhdFlags & 0x000020 != 0 { defaultFlags = readU32(bytes, p); p += 4 }
            case "tfdt":
                guard child.payload + 4 <= child.end else { continue }
                let version = bytes[child.payload]
                if version == 1 {
                    baseDecodeTime = readU64(bytes, child.payload + 4)
                } else {
                    baseDecodeTime = UInt64(readU32(bytes, child.payload + 4))
                }
            case "trun":
                trunBox = child
            default:
                break
            }
        }

        guard let trun = trunBox, trun.payload + 8 <= trun.end else { return }
        let track: Track? = trackID == videoTrack?.id ? videoTrack : (trackID == audioTrack?.id ? audioTrack : nil)
        guard let track = track else { return }

        let full = readU32(bytes, trun.payload)
        let flags = full & 0x00FF_FFFF
        let sampleCount = Int(readU32(bytes, trun.payload + 4))
        var p = trun.payload + 8

        var dataOffset: Int32?
        if flags & 0x000001 != 0 {
            dataOffset = Int32(bitPattern: readU32(bytes, p))
            p += 4
        }
        var firstSampleFlags: UInt32?
        if flags & 0x000004 != 0 {
            firstSampleFlags = readU32(bytes, p)
            p += 4
        }

        let trex = trexById[trackID]
        var base = moofStart
        if tfhdFlags & 0x000001 != 0, let explicitBase = baseDataOffset {
            base = explicitBase
        }
        var cursor = mdatPayload
        if let offset = dataOffset {
            cursor = base + Int(offset)
        }

        let durationDefault: UInt32 = defaultDuration != 0 ? defaultDuration : (trex?.duration ?? 0)
        let sizeDefault: UInt32 = defaultSize != 0 ? defaultSize : (trex?.size ?? 0)
        let flagsDefault: UInt32 = (tfhdFlags & 0x000020 != 0) ? defaultFlags : (trex?.flags ?? defaultFlags)

        var decodeTime = baseDecodeTime
        let timescale = Double(track.timescale)
        let version1 = bytes[trun.payload] == 1

        for index in 0..<sampleCount {
            var sampleDuration = durationDefault
            var sampleSize = sizeDefault
            var sampleFlags = flagsDefault
            var compositionOffset: Int64 = 0

            if flags & 0x000100 != 0 { sampleDuration = readU32(bytes, p); p += 4 }
            if flags & 0x000200 != 0 { sampleSize = readU32(bytes, p); p += 4 }
            if flags & 0x000400 != 0 { sampleFlags = readU32(bytes, p); p += 4 }
            if flags & 0x000800 != 0 {
                let raw = readU32(bytes, p)
                p += 4
                compositionOffset = version1 ? Int64(Int32(bitPattern: raw)) : Int64(raw)
            }
            if index == 0, let first = firstSampleFlags {
                sampleFlags = first
            }

            let size = Int(sampleSize)
            guard size > 0, cursor >= 0, cursor + size <= bytes.count else { break }

            let isKeyframe = (sampleFlags & 0x0001_0000) == 0
            let dtsUS = Int64((Double(decodeTime) / timescale * 1_000_000).rounded())
            let ctsUS = Int64((Double(compositionOffset) / timescale * 1_000_000).rounded())
            let durationUS = Int64((Double(sampleDuration) / timescale * 1_000_000).rounded())

            samples.append(Sample(
                isVideo: track.isVideo,
                format: track.format,
                data: Array(bytes[cursor..<(cursor + size)]),
                dtsUS: dtsUS,
                ptsUS: dtsUS + ctsUS,
                durationUS: max(1, durationUS),
                isKeyframe: isKeyframe
            ))

            cursor += size
            decodeTime = decodeTime &+ UInt64(sampleDuration)
        }
    }

    // MARK: - 박스 읽기 도우미

    private func childBoxes(_ bytes: [UInt8], _ start: Int, _ end: Int) -> [Box] {
        var boxes: [Box] = []
        var offset = start
        let limit = min(end, bytes.count)
        while offset + 8 <= limit {
            var size = Int(readU32(bytes, offset))
            let type = fourCC(bytes, offset + 4)
            var header = 8
            if size == 1 {
                guard offset + 16 <= limit else { break }
                let large = readU64(bytes, offset + 8)
                guard large <= UInt64(Int.max) else { break }
                size = Int(large)
                header = 16
            } else if size == 0 {
                size = limit - offset
            }
            guard size >= header, offset + size <= limit else { break }
            boxes.append(Box(type: type, start: offset, payload: offset + header, end: offset + size))
            offset += size
        }
        return boxes
    }

    private func readU16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= bytes.count else { return 0 }
        return (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    private func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    private func readU64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= bytes.count else { return 0 }
        return (UInt64(readU32(bytes, offset)) << 32) | UInt64(readU32(bytes, offset + 4))
    }

    private func fourCC(_ bytes: [UInt8], _ offset: Int) -> String {
        guard offset >= 0, offset + 4 <= bytes.count else { return "" }
        return String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii) ?? ""
    }
}

private extension CMVideoDimensions {
    var cgSize: CGSize {
        CGSize(width: Int(width), height: Int(height))
    }
}
