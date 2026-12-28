import Foundation

/// PC DuckCast `/state` 응답에서 앱이 쓰는 값만 추린 것.
struct PCState: Equatable {
    var mode: String = "screen"
    var title: String = ""
    var controlAllowed: Bool = false
    var controlLocked: Bool = false
    var controlApp: Bool = false
    var controlWindows: Bool = false
    var controlStopKey: String = ""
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
    /// v0.3.1 — `/state.playlist`: PC 가 재생목록을 틀고 있을 때 지금 편의 자리(없으면 nil).
    var playlistNow: PlaylistNow? = nil
    /// v0.3.2 · PC v0.10.1 — `/state.api.playlists == 1` 이면 8765 화면 PIN 쿠키만으로
    /// `/api/playlists`·`/api/playlist` 재생목록을 쓸 수 있다(8766 파일 서버 불필요).
    var apiPlaylists: Int = 0

    var hasScreenPlaylistAPI: Bool { apiPlaylists >= 1 }

    var isPlayingLink: Bool { mode == "media" }

    private static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let value = any as? Int { return value }
        if let text = any as? String { return Int(text) }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let number = any as? NSNumber { return number.doubleValue }
        if let value = any as? Double { return value }
        if let text = any as? String { return Double(text) }
        return nil
    }

    /// `/state.control` 이나 `/control-mode` 답의 `control` 을 이 상태에 덮어쓴다.
    static func applyControl(_ dict: [String: Any], to state: inout PCState) {
        if let value = dict["allowed"] as? Bool { state.controlAllowed = value }
        if let value = dict["locked"] as? Bool { state.controlLocked = value }
        if let value = dict["windows"] as? Bool { state.controlWindows = value }
        if let value = dict["app"] as? Bool { state.controlApp = value }
        if let value = dict["stop_key"] as? String { state.controlStopKey = value }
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
        if let rotate = root["rotate"] as? Int {
            state.rotate = rotate
        }
        if let kind = root["kind"] as? String {
            state.kind = kind
        }
        if let duration = doubleValue(root["duration"]) {
            state.duration = duration
        }
        if let files = intValue(root["files"]) {
            state.filesPort = max(0, files)
        }
        if let screen = root["screen"] as? [String: Any] {
            state.resting = screen["resting"] as? Bool ?? false
            state.streaming = screen["streaming"] as? Bool ?? true
            state.rotate = intValue(screen["rotate"]) ?? state.rotate
            state.captureSize = screen["capture"] as? String ?? ""
            state.streamSize = screen["stream"] as? String ?? ""
            state.fps = intValue(screen["fps"]) ?? 0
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
            state.apiPlaylists = intValue(api["playlists"]) ?? 0
        }
        if let vod = root["vod"] as? [String: Any] {
            state.vodHLS = vod["hls"] as? String ?? ""
            state.vodGeneration = intValue(vod["generation"]) ?? -1
            state.vodToken = vod["token"] as? String ?? ""
        }
        if let playlist = root["playlist"] as? [String: Any] {
            let name = playlist["name"] as? String ?? ""
            let count = intValue(playlist["count"]) ?? 0
            if !name.isEmpty || count > 0 {
                state.playlistNow = PlaylistNow(
                    name: name,
                    index: intValue(playlist["index"]) ?? 0,
                    number: intValue(playlist["number"]) ?? 0,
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
