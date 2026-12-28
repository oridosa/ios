import Foundation

/// `/state.qualities` 한 칸 (PC v0.6.6+, 앱 v0.3.3 화질 선택).
struct PCQuality: Identifiable, Equatable {
    let height: Int
    let label: String
    let current: Bool
    let ok: Bool
    let why: String

    var id: Int { height }

    /// 2160p 는 `4K` 로 보여 준다(4K · 1440p · 1080p · 720p …).
    var displayLabel: String {
        var text = label.isEmpty ? (height > 0 ? "\(height)p" : "원본") : label
        if height == 2160 {
            text = text.replacingOccurrences(of: "2160p", with: "4K")
        }
        return text
    }
}

/// PC `/api/clipboard` 의 복사한 링크 하나 (PC v0.10.2).
struct PCClipItem: Identifiable, Equatable {
    let id: String
    let url: String
    let host: String
    let title: String
    let age: Int

    static func list(from json: [String: Any]) -> [PCClipItem] {
        guard let rows = json["items"] as? [[String: Any]] else { return [] }
        var result: [PCClipItem] = []
        for row in rows {
            guard let id = row["id"] as? String, !id.isEmpty,
                  let url = row["url"] as? String, !url.isEmpty else { continue }
            result.append(PCClipItem(
                id: id,
                url: url,
                host: row["host"] as? String ?? "",
                title: row["title"] as? String ?? "",
                age: pcIntValue(row["age"]) ?? 0
            ))
        }
        return result
    }
}

private func pcIntValue(_ any: Any?) -> Int? {
    if let number = any as? NSNumber { return number.intValue }
    if let value = any as? Int { return value }
    if let text = any as? String { return Int(text) }
    return nil
}

private func pcDoubleValue(_ any: Any?) -> Double? {
    if let number = any as? NSNumber { return number.doubleValue }
    if let value = any as? Double { return value }
    if let text = any as? String { return Double(text) }
    return nil
}

/// PC DuckCast `/state` 응답에서 앱이 쓰는 값만 추린 것.
struct PCState: Equatable {
    var mode: String = "screen"
    var title: String = ""
    /// `/state.play` — 새 영상을 틀 때마다 1씩 오른다(v0.3.3: 지금 재생 중인 링크 주소 추적).
    var playId: Int = 0
    var controlAllowed: Bool = false
    var controlLocked: Bool = false
    var controlApp: Bool = false
    var controlWindows: Bool = false
    var controlStopKey: String = ""
    /// v0.3.3 · PC v0.10.2 — `/state.control.keys`: 지금 누를 수 있는 단축키 이름
    /// (`Win+Shift+S`·`Escape`·`Ctrl+Z`·`Ctrl+Y`).
    var controlKeys: [String] = []
    var resting: Bool = false
    var streaming: Bool = true
    var captureSize: String = ""
    var streamSize: String = ""
    var rotate: Int = 0
    var fps: Int = 0
    var width: Int = 0
    var height: Int = 0
    var kind: String = ""
    var duration: Double = 0
    /// PC 파일 주고받기 https 포트(v0.7.0+). 꺼져 있으면 0.
    var filesPort: Int = 0
    /// v0.10.0 — 영상 링크 조각의 HLS 목록 주소(AVPlayer 로 바로 재생). 없으면 빈 문자열.
    var vodHLS: String = ""
    var vodGeneration: Int = -1
    var vodToken: String = ""
    /// v0.3.3 · PC v0.10.2 — 조각 0초가 원본의 몇 초인지(`vod.start`)와 만들어 둔 길이(`vod.media`).
    var vodStart: Double = 0
    var vodMedia: Double = 0
    /// v0.3.3 · PC v0.10.2 — 화질 목록(`qualities`)·모드(`quality_mode`)·지금 높이(`height`).
    var qualityMode: String = "auto"
    var qualityHeight: Int = 0
    var qualities: [PCQuality] = []
    /// v0.3.1 — `/state.playlist`: PC 가 재생목록을 틀고 있을 때 지금 편의 자리(없으면 nil).
    var playlistNow: PlaylistNow? = nil
    /// v0.3.2 · PC v0.10.1 — `/state.api.playlists == 1` 이면 8765 화면 PIN 쿠키만으로
    /// `/api/playlists`·`/api/playlist` 재생목록을 쓸 수 있다(8766 파일 서버 불필요).
    var apiPlaylists: Int = 0
    /// v0.3.3 · PC v0.10.2 — `/state.api.clipboard == 1` 이면 `GET /api/clipboard` 로
    /// PC 에서 복사한 링크를 볼 수 있다.
    var apiClipboard: Int = 0

    var hasScreenPlaylistAPI: Bool { apiPlaylists >= 1 }
    var hasClipboardAPI: Bool { apiClipboard >= 1 }

    var isPlayingLink: Bool { mode == "media" }

    /// `/state.control` 이나 `/control-mode` 답의 `control` 을 이 상태에 덮어쓴다.
    static func applyControl(_ dict: [String: Any], to state: inout PCState) {
        if let value = dict["allowed"] as? Bool { state.controlAllowed = value }
        if let value = dict["locked"] as? Bool { state.controlLocked = value }
        if let value = dict["windows"] as? Bool { state.controlWindows = value }
        if let value = dict["app"] as? Bool { state.controlApp = value }
        if let value = dict["stop_key"] as? String { state.controlStopKey = value }
        if let keys = dict["keys"] as? [String] {
            state.controlKeys = keys
        } else if let keys = dict["keys"] as? [Any] {
            state.controlKeys = keys.compactMap { $0 as? String }
        }
    }

    static func parseQualities(_ any: Any?) -> [PCQuality] {
        guard let rows = any as? [[String: Any]] else { return [] }
        var result: [PCQuality] = []
        for row in rows {
            let height = pcIntValue(row["height"]) ?? 0
            let label = row["label"] as? String ?? ""
            let current = row["current"] as? Bool ?? false
            let ok = row["ok"] as? Bool ?? true
            let why = row["why"] as? String ?? ""
            result.append(PCQuality(height: height, label: label, current: current, ok: ok, why: why))
        }
        return result
    }

    /// `/state` 뿐 아니라 `POST /quality` 의 답(`quality_state`)에서도 화질 칸만 덮어쓴다.
    static func applyQuality(_ dict: [String: Any], to state: inout PCState) {
        if let mode = dict["quality_mode"] as? String, !mode.isEmpty {
            state.qualityMode = mode
        }
        if let height = pcIntValue(dict["height"]) {
            state.qualityHeight = height
        }
        if let rows = dict["qualities"] {
            state.qualities = parseQualities(rows)
        }
    }

    static func parse(_ data: Data) -> PCState? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        var state = PCState()
        if let mode = root["mode"] as? String, !mode.isEmpty {
            state.mode = mode
        }
        if let title = root["title"] as? String {
            state.title = title
        }
        if let play = pcIntValue(root["play"]) {
            state.playId = play
        }
        if let rotate = pcIntValue(root["rotate"]) {
            state.rotate = rotate
        }
        if let kind = root["kind"] as? String {
            state.kind = kind
        }
        if let duration = pcDoubleValue(root["duration"]) {
            state.duration = duration
        }
        if let files = pcIntValue(root["files"]) {
            state.filesPort = max(0, files)
        }
        if let screen = root["screen"] as? [String: Any] {
            state.resting = screen["resting"] as? Bool ?? false
            state.streaming = screen["streaming"] as? Bool ?? true
            state.rotate = pcIntValue(screen["rotate"]) ?? state.rotate
            state.captureSize = screen["capture"] as? String ?? ""
            state.streamSize = screen["stream"] as? String ?? ""
            state.fps = pcIntValue(screen["fps"]) ?? 0
            let parts = state.streamSize.lowercased().split(separator: "x")
            if parts.count == 2 {
                state.width = Int(parts[0]) ?? 0
                state.height = Int(parts[1]) ?? 0
            }
        }
        if let control = root["control"] as? [String: Any] {
            applyControl(control, to: &state)
        }
        if let api = root["api"] as? [String: Any] {
            state.apiPlaylists = pcIntValue(api["playlists"]) ?? 0
            state.apiClipboard = pcIntValue(api["clipboard"]) ?? 0
        }
        if let vod = root["vod"] as? [String: Any] {
            state.vodHLS = vod["hls"] as? String ?? ""
            state.vodGeneration = pcIntValue(vod["generation"]) ?? -1
            state.vodToken = vod["token"] as? String ?? ""
            state.vodStart = pcDoubleValue(vod["start"]) ?? 0
            state.vodMedia = pcDoubleValue(vod["media"]) ?? 0
        }
        // 화질 — `/state`(영상 재생 중)에는 `quality_mode`·`height`·`qualities` 가 실려 온다.
        applyQuality(root, to: &state)
        if let playlist = root["playlist"] as? [String: Any] {
            let name = playlist["name"] as? String ?? ""
            let count = pcIntValue(playlist["count"]) ?? 0
            if !name.isEmpty || count > 0 {
                state.playlistNow = PlaylistNow(
                    name: name,
                    index: pcIntValue(playlist["index"]) ?? 0,
                    number: pcIntValue(playlist["number"]) ?? 0,
                    count: count,
                    title: playlist["title"] as? String ?? "",
                    hasNext: playlist["has_next"] as? Bool ?? false,
                    hasPrev: playlist["has_prev"] as? Bool ?? false
                )
            }
        }
        return state
    }
}

/// v0.9.0 `/windows` 응답의 창 한 칸.
struct PCWindow: Identifiable, Equatable {
    let id: String
    let name: String
    let title: String
    let small: Bool
    let now: Bool

    static func list(from json: [String: Any]) -> [PCWindow] {
        guard let rows = json["windows"] as? [[String: Any]] else { return [] }
        var result: [PCWindow] = []
        for row in rows {
            guard let id = row["id"] as? String, !id.isEmpty else { continue }
            result.append(PCWindow(
                id: id,
                name: row["name"] as? String ?? "",
                title: row["title"] as? String ?? "",
                small: row["small"] as? Bool ?? false,
                now: row["now"] as? Bool ?? false
            ))
        }
        return result
    }
}
