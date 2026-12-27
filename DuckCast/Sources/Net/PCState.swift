import Foundation

/// PC DuckCast `/state` 응답에서 앱이 쓰는 값만 추린 것.
struct PCState: Equatable {
    var mode: String = "screen"
    var title: String = ""
    var controlAllowed: Bool = false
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

    var isPlayingLink: Bool { mode == "media" }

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
        if let screen = root["screen"] as? [String: Any] {
            state.resting = screen["resting"] as? Bool ?? false
            state.streaming = screen["streaming"] as? Bool ?? true
            state.rotate = screen["rotate"] as? Int ?? state.rotate
            state.captureSize = screen["capture"] as? String ?? ""
            state.streamSize = screen["stream"] as? String ?? ""
            state.fps = screen["fps"] as? Int ?? 0
            let parts = state.streamSize.lowercased().split(separator: "x")
            if parts.count == 2 {
                state.width = Int(parts[0]) ?? 0
                state.height = Int(parts[1]) ?? 0
            }
        }
        if let control = root["control"] as? [String: Any] {
            state.controlAllowed = control["allowed"] as? Bool ?? false
            state.controlWindows = control["windows"] as? Bool ?? false
            state.controlStopKey = control["stop_key"] as? String ?? ""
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
