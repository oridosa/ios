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

/// PC `/api/clipboard` 의 `items` — 틀 수 있는 링크 하나 (PC v0.10.2, 규격 다에서도 유지).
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

/// v0.3.12 · PC v0.10.10 (클로드 #867 규격 다) — PC `/api/clipboard` 의 `texts` 한 줄.
/// `preview` 는 앞 200자, `secret == true` 인 항목은 `preview` 가 비어 있고
/// `GET /api/clipboard/text?id=..` 로 받아야 한다.
struct PCClipTextItem: Identifiable, Equatable {
    let id: String
    let age: Int
    let length: Int
    let preview: String
    let secret: Bool
    let link: String

    /// 비밀일 수 있는 글은 내용 대신 길이만 보여 준다.
    var displayText: String {
        if secret || preview.isEmpty { return "비밀일 수 있는 글 · \(max(length, preview.count))자" }
        return preview
    }

    /// 복사할 때 전체 글을 따로 받아야 하는지(비밀 글·미리보기보다 긴 글).
    var needsFetch: Bool { secret || preview.isEmpty || length > preview.count }

    static func list(from json: [String: Any]) -> [PCClipTextItem] {
        guard let rows = json["texts"] as? [[String: Any]] else { return [] }
        var result: [PCClipTextItem] = []
        for row in rows {
            guard let id = row["id"] as? String, !id.isEmpty else { continue }
            let preview = row["preview"] as? String ?? ""
            let secret = row["secret"] as? Bool ?? false
            let length = pcIntValue(row["length"]) ?? preview.count
            result.append(PCClipTextItem(
                id: id,
                age: pcIntValue(row["age"]) ?? 0,
                length: max(0, length),
                preview: preview,
                secret: secret,
                link: row["link"] as? String ?? ""
            ))
        }
        return result
    }
}

/// v0.3.12 · PC v0.10.10 (클로드 #867 규격 다) — PC `/api/clipboard` 의 `images` 한 장(최근 2장, PNG).
/// 썸네일은 `GET /api/clipboard/image?id=..&w=320`, 원본은 `w` 없이 받는다.
struct PCClipImage: Identifiable, Equatable {
    let id: String
    let age: Int
    let width: Int
    let height: Int
    let bytes: Int

    static func list(from json: [String: Any]) -> [PCClipImage] {
        guard let rows = json["images"] as? [[String: Any]] else { return [] }
        var result: [PCClipImage] = []
        for row in rows {
            guard let id = row["id"] as? String, !id.isEmpty else { continue }
            result.append(PCClipImage(
                id: id,
                age: pcIntValue(row["age"]) ?? 0,
                width: pcIntValue(row["w"]) ?? 0,
                height: pcIntValue(row["h"]) ?? 0,
                bytes: pcIntValue(row["bytes"]) ?? 0
            ))
            if result.count >= 2 { break }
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

/// v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — `/state.now`: 지금 실제로 열린 영상.
/// 목록에서 튼 것이 아니면 `list` 가 빈 글자 · `index` -1, `id` 는 `최근 재생` 번호다. 멈추면 nil.
struct PCNowPlaying: Equatable {
    var id: String = ""
    var title: String = ""
    var list: String = ""
    var index: Int = -1
    var number: Int = 0
    var count: Int = 0
}

/// v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — `/state.chat`: 한 줄 대화 상태(외부 연결이 열려 있는 동안만).
struct PCChatState: Equatable {
    var open: Bool = false
    var room: String = ""
    var n: Int = 0
}

/// `GET /api/chat?since=N` · `POST /api/chat` 응답의 한 줄.
struct PCChatItem: Identifiable, Equatable {
    let n: Int
    let from: String
    let name: String
    let text: String
    let at: Double
    var id: Int { n }

    static func list(from json: [String: Any]) -> [PCChatItem] {
        guard let rows = json["items"] as? [[String: Any]] else { return [] }
        var result: [PCChatItem] = []
        for row in rows {
            let n = pcIntValue(row["n"]) ?? 0
            let text = row["text"] as? String ?? ""
            guard n > 0, !text.isEmpty else { continue }
            var at = 0.0
            if let number = row["at"] as? NSNumber { at = number.doubleValue }
            result.append(PCChatItem(n: n, from: row["from"] as? String ?? "",
                                     name: row["name"] as? String ?? "", text: text, at: at))
        }
        return result
    }
}

/// v0.3.14 빌드 31 · PC v0.10.15 — `외부 연결` 로 지금 들어와 있는 기기 한 대(토큰·원문 주소는 없다).
/// PC `v0.10.15` 규격: `/state.door.devices` 의 `{id, kind, name, since, seen, hand, jobs, state, me}`.
/// v0.3.15 빌드 32 — **`hand` 는 권한**(`view`/`control`)이고 **`using` 은 지금 실제로 조종 중인지**다.
struct PCConnectedDevice: Identifiable, Equatable {
    let id: String
    /// `앱` · `웹 검수` · `웹 조종` · `TV` … 사람이 읽는 종류 이름.
    var kindLabel: String = ""
    /// PC 가 준 표시용 기기 이름(예: `아이패드 앱`). 없으면 빈 문자열.
    var displayName: String = ""
    /// 연결한 시각(epoch 초). 모르면 0.
    var connectedAt: Double = 0
    /// PC 가 시각을 이미 글자로 준 경우(`"01:42"`·`"01:42:10"`) 그 글자.
    var connectedText: String = ""
    /// 조종 **권한**(`hand == "control"`). 지금 조종 중인지는 `using` 이다.
    var controlling: Bool = false
    /// v0.3.15 빌드 32 — `using`: 지금 이 기기가 실제로 PC 를 조종 중인지(권한과 사용은 다르다).
    var using: Bool = false
    /// v0.3.15 빌드 32 — `hand == "view"` — 보기만 권한인지.
    var viewOnlyHand: Bool = false
    /// 일시정지 상태인지(`state == "paused"`).
    var paused: Bool = false
    /// v0.3.15 빌드 32 — 이 기기에 허용 작업(`jobs`)이 켜져 있는지.
    var jobs: Bool = false
    /// v0.3.15 빌드 32 — `me == true` 면 지금 이 앱이 보고 있는 줄(내 기기).
    var isMe: Bool = false
}

/// v0.3.15 빌드 32 · PC v0.10.15 — `/state.door.jobs = {on, folder, busy}` (허용 작업 상태 · 폴더는 이름만).
struct PCDoorJobs: Equatable {
    var on: Bool = false
    var folder: String = ""
    var busy: Bool = false
}

/// PC DuckCast `/state` 응답에서 앱이 쓰는 값만 추린 것.
struct PCState: Equatable {
    var mode: String = "screen"
    /// v0.3.11 · 클로드 #854 — `/state` 맨 바깥의 `generation`. 영상(vod)이 없는 생방송 링크는
    /// `vod.generation` 이 -1 이라 이 값으로 화면 전환 뒤 새 영상인지 가른다.
    /// PC 앱을 다시 켜면 0 부터 다시 시작한다.
    var generation: Int = 0
    var title: String = ""
    /// v0.3.13 빌드 26 · PC v0.10.12 (`#890`) — `/state` 맨 바깥 `error`: PC 가 영상(링크) 재생 중 알려 주는 문제
    /// (예: "원본이 자꾸 끊겨서 영상을 이어 가지 못했어요…"). 없으면 빈 문자열.
    var stateError: String = ""
    /// `/state.play` — 새 영상을 틀 때마다 1씩 오른다(v0.3.3: 지금 재생 중인 링크 주소 추적).
    var playId: Int = 0
    var controlAllowed: Bool = false
    var controlLocked: Bool = false
    var controlApp: Bool = false
    var controlWindows: Bool = false
    var controlStopKey: String = ""
    /// v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — 조종이 꺼진 까닭(`off_reason`: hotkey|pc|left|pin|other),
    /// 해제 횟수(`off_no`: 해제마다 1씩 커진다), PC 안내 글(`off_text`). 켜져 있으면 빈 글자. 없으면 옛 PC.
    var controlOffReason: String = ""
    var controlOffNo: Int = 0
    var controlOffText: String = ""
    /// `/state.control.keys`: 지금 누를 수 있는 단축키 이름
    /// (`Win+Shift+S`·`Escape`·`Ctrl+Z`·`Ctrl+Y` … PC v0.10.3 은 조합키도).
    var controlKeys: [String] = []
    var resting: Bool = false
    var streaming: Bool = true
    var captureSize: String = ""
    var streamSize: String = ""
    var rotate: Int = 0
    var fps: Int = 0
    /// v0.3.4 · PC v0.10.3 — `/state.screen.fps_real`: PC 가 실제로 내보내는 fps.
    var fpsReal: Int = 0
    var width: Int = 0
    var height: Int = 0
    var kind: String = ""
    var duration: Double = 0
    /// PC 파일 주고받기 https 포트(v0.7.0+). 꺼져 있으면 0. 밖 주소에서는 늘 0.
    var filesPort: Int = 0
    /// v0.10.0 — 영상 링크 조각의 HLS 목록 주소(AVPlayer 로 바로 재생). 없으면 빈 문자열.
    var vodHLS: String = ""
    var vodGeneration: Int = -1
    var vodToken: String = ""
    /// v0.3.3 · PC v0.10.2 — 조각 0초가 원본의 몇 초인지(`vod.start`)와 만들어 둔 길이(`vod.media`).
    var vodStart: Double = 0
    var vodMedia: Double = 0
    /// v0.3.10 · PC v0.10.8 (클로드 #851 규격 나) — `vod.mending == true` 면 PC 가 끊긴 영상을 다시 잇는 중이다.
    var vodMending: Bool = false
    /// v0.3.3 · PC v0.10.2 — 화질 목록(`qualities`)·모드(`quality_mode`)·지금 높이(`height`).
    var qualityMode: String = "auto"
    var qualityHeight: Int = 0
    var qualities: [PCQuality] = []
    /// v0.3.1 — `/state.playlist`: PC 가 재생목록을 틀고 있을 때 지금 편의 자리(없으면 nil).
    var playlistNow: PlaylistNow? = nil
    /// v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — `/state.now`: 지금 실제로 열린 영상(없으면 nil).
    var nowPlaying: PCNowPlaying? = nil
    /// v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — `/state.chat`(한 줄 대화) 상태. 없으면 nil.
    var chatState: PCChatState? = nil
    /// v0.3.14 빌드 27 · PC v0.10.13 — `/state.api.chat == 1` 이면 `GET /api/chat`·`POST /api/chat` 을 쓸 수 있다.
    var apiChat: Int = 0
    /// v0.3.14 빌드 31 · PC v0.10.15 — `/state` 가 알려 주는 `외부 연결` 접속 기기 목록(토큰 없음). 없으면 빈 배열.
    var connectedDevices: [PCConnectedDevice] = []
    /// 접속 기기 수 — 목록 없이 수만 알려 줘도 `들어온 N대` 로 보여 준다. 모르면 -1.
    var connectedDeviceCount: Int = -1
    /// v0.3.14 빌드 31 · PC v0.10.15 — `/state.api.devices == 1` 이면 `/state.door.devices` 접속 기기 목록을 준다.
    var apiDevices: Int = 0
    /// v0.3.14 빌드 28 · PC v0.10.13 `#896` — `/state.api.recent == 1` 이면 `POST /api/playlist do=open` 으로
    /// 재생목록에 넣지 않고 링크를 바로 튼다(임시 `최근 재생` 작업 목록을 만들지 않는다).
    var apiRecent: Int = 0
    /// v0.3.2 · PC v0.10.1 — `/state.api.playlists == 1` 이면 8765 화면 PIN 쿠키만으로
    /// `/api/playlists`·`/api/playlist` 재생목록을 쓸 수 있다(8766 파일 서버 불필요).
    var apiPlaylists: Int = 0
    /// v0.3.3 · PC v0.10.2 — `/state.api.clipboard == 1` 이면 `GET /api/clipboard` 로
    /// PC 에서 복사한 링크를 볼 수 있다.
    var apiClipboard: Int = 0
    /// v0.3.4 · PC v0.10.3 — `/state.api.modes == 1` 이면 `/ws?mode=smooth|instant` 를 쓸 수 있다.
    var apiModes: Int = 0
    /// v0.3.4 · PC v0.10.3 — `/state.api.stats == 1` 이면 5초마다 `{"t":"st",…}` 를 보낸다.
    var apiStats: Int = 0
    /// v0.3.6 · PC v0.10.4 — `/state.api.power == 1` 이면 `POST /power`(d=sleep|wake) 로 절전모드를 켜고 끈다.
    var apiPower: Int = 0
    /// v0.3.6 · PC v0.10.4 — `/state.api.outside == 1` 이면 앱에서 `POST /outside` 로 외부 연결을 제어한다.
    var apiOutside: Int = 0
    /// v0.3.7 · PC v0.10.5 (규격 다) — `/state.api.leave == 1` 이면 [연결 끊기]·다른 주소로 옮길 때 `POST /leave` 로 자리를 바로 비운다.
    var apiLeave: Int = 0
    /// v0.3.12 · PC v0.10.10 (클로드 #867 규격 라) — `/state.api.bright == 1` 이면 `POST /bright` 로 모니터 밝기를 조절한다.
    var apiBright: Int = 0
    /// v0.3.13 · PC v0.10.12 — `/state.api.current_url == 1` 이면 `GET /current_url` 로 PC 브라우저의 현재 주소를 읽는다.
    var apiCurrentURL: Int = 0
    /// v0.3.13 · PC v0.10.12 — `/state.api.privacy == 1` 이면 `POST /privacy`(on=1|0) 로 프라이버시 가림막을 켜고 끈다.
    var apiPrivacy: Int = 0
    /// v0.3.13 빌드 25 · PC v0.10.12 — `/state.api.shutdown == 1` 이면 `POST /api/shutdown`(confirm=1)으로
    /// 송출을 중지하고 PC를 종료할 수 있다.
    var apiShutdown: Int = 0
    /// v0.3.13 · PC v0.10.12 — `/state.screen.privacy`: PC 모니터 프라이버시 검은 가림막이 켜져 있는지.
    var privacy: Bool = false
    /// v0.3.13 · PC v0.10.12 — `/state.screen.privacy_info`: `can`(켤 수 있는지 · nil 이면 모름), `reason`(안 되는 까닭), `off`(꺼진 까닭: key·left·stopped·sleep·failed).
    var privacyCan: Bool? = nil
    var privacyReason: String = ""
    var privacyOff: String = ""
    /// v0.3.13 빌드 26 · PC v0.10.12 (`#890`) — `/state.screen.privacy_info.error`: PC 가 사람에게 보여 줄 글.
    /// `can == false` 면 raw `reason`(`old_windows`·`no_key` …) 대신 이 글을 먼저 보여 준다.
    var privacyError: String = ""
    /// v0.3.13 빌드 26 · PC v0.10.12 (`#890`) — `/state.shutdown`: PC 끄기 카운트다운 중이면 `left`(남은 초),
    /// 윈도우가 종료를 거절했으면 `left: 0` + `error`. 안 세고 있으면 `null` → nil.
    var shutdownLeft: Int? = nil
    var shutdownError: String? = nil
    /// v0.3.12 — `/state.screen.bright`: `{on, level, busy, can, note}` (밝기·어둡게 상태).
    var brightOn: Bool = false
    var brightLevel: Int? = nil
    var brightBusy: Bool = false
    /// `can`: bool 또는 null(모를 때). nil 이면 아직 모른다.
    var brightCan: Bool? = nil
    var brightNote: String = ""
    /// v0.3.6 · PC v0.10.4 — `/state.clips`: PC 클립보드 번호. 바뀌면 `GET /api/clipboard` 로 다시 받는다.
    var clipsTick: Int = 0

    /// v0.3.4 · PC v0.10.3 — `/state.source`: 지금 트는 링크(`kind`="link"·`url`·`host`) 또는 PC 파일(`kind`="file").
    var sourceKind: String = ""
    var sourceURL: String = ""
    var sourceHost: String = ""

    /// v0.3.4 — PC 화면 송출 설정(`/state.screen` 의 res·fps·quality·presets).
    var screenRes: String = ""
    var screenFps: Int = 0
    var screenQuality: String = ""
    var screenResPresets: [String] = []
    var screenFpsPresets: [Int] = []
    var screenQualityPresets: [String] = []
    /// v0.3.6 · PC v0.10.4 — `/state.screen.sound_to`(`"device"`|`"both"`)와 안 되는 까닭(`sound_to_note`).
    var screenSoundTo: String = ""
    var screenSoundToNote: String = ""
    /// v0.3.6 · PC v0.10.4 — `/state.screen.sleeping`: PC 화면이 절전모드로 어두워진 상태인지.
    var sleeping: Bool = false
    /// v0.3.11 빌드 18 · 클로드 #859 (규격 다) — `/state.screen.quick.make_ms`·`by`(gpu|cpu):
    /// 즉각 모드 영상 압축에 걸린 시간(ms)과 누가 했는지. 없으면 nil.
    var quickMakeMS: Int? = nil
    var quickBy: String? = nil

    /// v0.3.4 · PC v0.10.3 — 밖 주소(`/state.outside`): 남은 초(`left`)와 열어 둔 전체 초(`most`).
    /// 0 이면 집 안 주소다. v0.3.6 · PC v0.10.4 — 밖에서 들어온 앱에만 내려온다(집 안에서는 `null`).
    var outsideLeft: Int = 0
    var outsideMost: Int = 0
    /// v0.3.6 · PC v0.10.4 (#807-7, #809) — `/state.door`(집·밖 모두): `phase`(off|opening|open)·`left`·`most`·`can`.
    var doorPhase: String = ""
    var doorLeft: Int = 0
    var doorMost: Int = 0
    var doorCan: Bool = false
    /// v0.3.7 · PC v0.10.5 (규격 가) — `/state.door.why`: `can == false` 인 까닭(예: "PC 에서 연결 프로그램을 받는 중이에요(37%)").
    var doorWhy: String = ""
    /// v0.3.15 빌드 32 · PC v0.10.15 — 이 기기가 PC 에서 일시정지됐는지(`/state.paused == true`).
    /// 일시정지 동안 `/state` 는 200 에 `paused: true` 로 오고 나머지 요청은 423 `paused` 다.
    var paused: Bool = false
    /// v0.3.15 빌드 32 · PC v0.10.15 — `/state.control.why`: 조종이 안 되는 까닭 글(보기만이면 `보기만` 안내).
    var controlWhy: String = ""
    /// v0.3.15 빌드 32 · PC v0.10.15 — `/state.door.jobs`: 허용 작업 상태(폴더 이름만 · 켜기는 PC 에서만).
    var doorJobs: PCDoorJobs = PCDoorJobs()
    /// `door.jobs` 칸이 실제로 왔는지(옛 PC 에서는 없다).
    var hasDoorJobs: Bool = false

    /// v0.3.15 빌드 32 · PC v0.10.15 — PC 가 이 기기를 **보기만**(`403 view_only`)으로 묶어 두었는지.
    /// `/state.control.allowed == false` 이고 그 까닭(`control.why`)이 보기만 안내이거나,
    /// 내 줄(`me == true`)의 권한(`hand`)이 `view` 일 때다. 이때는 조종·재생목록·클립보드·설정이 403 `view_only` 로,
    /// 화면과 한 줄 대화만 열린다(로그아웃·연결 끊김이 아니다).
    var viewOnly: Bool {
        if controlAllowed { return false }
        if controlWhy.contains("보기만") { return true }
        return connectedDevices.contains { $0.isMe && $0.viewOnlyHand }
    }

    var hasScreenPlaylistAPI: Bool { apiPlaylists >= 1 }
    var hasClipboardAPI: Bool { apiClipboard >= 1 }
    var hasStreamModes: Bool { apiModes >= 1 }
    var hasStreamStats: Bool { apiStats >= 1 }
    var hasPowerAPI: Bool { apiPower >= 1 }
    var hasOutsideAPI: Bool { apiOutside >= 1 }
    var hasLeaveAPI: Bool { apiLeave >= 1 }
    /// v0.3.12 · PC v0.10.10 — `api.clipboard == 2` 면 글·이미지 목록(`texts`·`images`)도 내려온다.
    var hasClipboardV2: Bool { apiClipboard >= 2 }
    /// v0.3.12 · PC v0.10.10 (규격 라) — `api.bright == 1` 이면 `POST /bright` 를 쓸 수 있다.
    var hasBrightAPI: Bool { apiBright >= 1 }
    /// v0.3.13 · PC v0.10.12 — 원탭 `현재 주소`(`GET /current_url`)·`프라이버시`(`POST /privacy`)를 쓸 수 있는지.
    var hasCurrentURLAPI: Bool { apiCurrentURL >= 1 }
    var hasPrivacyAPI: Bool { apiPrivacy >= 1 }
    /// v0.3.13 빌드 25 · PC v0.10.12 — `≡` 메뉴의 [중지 후 시스템 종료]를 쓸 수 있는지.
    var hasShutdownAPI: Bool { apiShutdown >= 1 }
    /// v0.3.14 빌드 27 · PC v0.10.13 — 한 줄 대화(`/api/chat`)를 쓸 수 있는지.
    var hasChatAPI: Bool { apiChat >= 1 }
    /// v0.3.14 빌드 31 · PC v0.10.15 — `/state.door.devices` 접속 기기 목록을 알려 주는지.
    var hasDevicesAPI: Bool { apiDevices >= 1 }
    /// v0.3.14 빌드 28 · PC v0.10.13 `#896` — 목록 없이 바로 트는 `do=open` 을 쓸 수 있는지.
    var hasRecentAPI: Bool { apiRecent >= 1 }
    var hasSoundToSetting: Bool { !screenSoundTo.isEmpty }
    var isOutside: Bool { outsideMost > 0 || outsideLeft > 0 }

    /// v0.3.14 — PC 가 알려 준 조종 멈춤 단축키(`/state.control.stop_key`, 예: `Win+Shift+Q`).
    /// PC 가 알려 주지 않으면 기본 `Win+Shift+Q`.
    var stopKeyLabel: String {
        let trimmed = controlStopKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Win+Shift+Q" : trimmed
    }

    /// v0.3.11 빌드 18 · 규격 다 — 연결 정보 카드에 보여 줄 즉각 모드 압축 문구(값이 없으면 nil).
    /// 예: `"압축 12ms · GPU"` · `"압축 15ms · CPU"`.
    var quickSummary: String? {
        guard let ms = quickMakeMS else { return nil }
        var text = "압축 \(ms)ms"
        if let by = quickBy, !by.isEmpty {
            text += " · \(by.uppercased())"
        }
        return text
    }

    var isPlayingLink: Bool { mode == "media" }

    /// `/state.control` 이나 `/control-mode` 답의 `control` 을 이 상태에 덮어쓴다.
    static func applyControl(_ dict: [String: Any], to state: inout PCState) {
        if let value = dict["allowed"] as? Bool { state.controlAllowed = value }
        if let value = dict["locked"] as? Bool { state.controlLocked = value }
        if let value = dict["windows"] as? Bool { state.controlWindows = value }
        if let value = dict["app"] as? Bool { state.controlApp = value }
        if let value = dict["stop_key"] as? String { state.controlStopKey = value }
        // v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — 조종이 꺼진 까닭·횟수·안내 글. 없으면 옛 PC.
        if let value = dict["off_reason"] as? String { state.controlOffReason = value }
        if let value = pcIntValue(dict["off_no"]) { state.controlOffNo = value }
        if let value = dict["off_text"] as? String { state.controlOffText = value }
        // v0.3.15 빌드 32 · PC v0.10.15 — 조종이 안 되는 까닭 글(보기만이면 `보기만` 안내가 온다).
        if let value = dict["why"] as? String { state.controlWhy = value }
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

    /// `/state.screen.bright`(또는 `POST /bright` 답의 `bright`·`screen.bright`)를 읽는다.
    static func applyBright(_ dict: [String: Any], to state: inout PCState) {
        if let on = dict["on"] as? Bool { state.brightOn = on }
        state.brightLevel = pcIntValue(dict["level"])
        state.brightBusy = dict["busy"] as? Bool ?? false
        state.brightCan = dict["can"] as? Bool
        state.brightNote = dict["note"] as? String ?? ""
    }

    /// v0.3.13 · PC v0.10.12 — `/state.screen.privacy`(또는 `POST /privacy` 답의 `privacy`·`screen.privacy`)를 읽는다.
    /// bool · 숫자(1/0) · 문자열("1"/"true") · `{on: true}` 어느 꼴이 와도 받는다.
    static func applyPrivacy(_ any: Any?, to state: inout PCState) {
        guard let any = any else { return }
        if let flag = any as? Bool {
            state.privacy = flag
            return
        }
        if let number = any as? NSNumber {
            state.privacy = number.intValue != 0
            return
        }
        if let text = any as? String {
            state.privacy = (text == "1" || text.lowercased() == "true" || text.lowercased() == "on")
            return
        }
        if let dict = any as? [String: Any] {
            if let on = dict["on"] as? Bool {
                state.privacy = on
            } else if let value = pcIntValue(dict["on"]) {
                state.privacy = value != 0
            }
        }
    }

    /// `/state.screen` (또는 `POST /screen-settings` 답의 `screen`)에서 PC 화면 송출 설정을 읽는다.
    static func applyScreen(_ dict: [String: Any], to state: inout PCState) {
        if let res = dict["res"] as? String, !res.isEmpty { state.screenRes = res }
        if let fps = pcIntValue(dict["fps"]) { state.screenFps = fps }
        if let quality = dict["quality"] as? String, !quality.isEmpty { state.screenQuality = quality }
        if let fpsReal = pcIntValue(dict["fps_real"]) { state.fpsReal = max(0, fpsReal) }
        // v0.3.11 빌드 18 · 클로드 #859 (규격 다) — `/state.screen.quick`: 압축 시간(ms)과 gpu/cpu.
        if let quick = dict["quick"] as? [String: Any] {
            state.quickMakeMS = pcIntValue(quick["make_ms"])
            if let by = quick["by"] as? String, !by.isEmpty {
                state.quickBy = by.lowercased()
            } else {
                state.quickBy = nil
            }
        }
        // v0.3.6 · PC v0.10.4 — 수신 기기에서만 소리(sound_to)와 안 되는 까닭(sound_to_note).
        if let soundTo = dict["sound_to"] as? String, !soundTo.isEmpty {
            state.screenSoundTo = soundTo
            state.screenSoundToNote = dict["sound_to_note"] as? String ?? ""
        }
        // v0.3.12 · PC v0.10.10 (클로드 #867 규격 라) — `/state.screen.bright`: {on, level, busy, can, note}.
        if let bright = dict["bright"] as? [String: Any] {
            applyBright(bright, to: &state)
        }
        // v0.3.13 · PC v0.10.12 — `/state.screen.privacy`: 프라이버시 가림막 상태(bool · 1/0 · {on}).
        applyPrivacy(dict["privacy"], to: &state)
        if let info = dict["privacy_info"] as? [String: Any] {
            state.privacyCan = info["can"] as? Bool
            state.privacyReason = info["reason"] as? String ?? ""
            state.privacyOff = info["off"] as? String ?? ""
            state.privacyError = info["error"] as? String ?? ""
        }
        if let presets = dict["presets"] as? [String: Any] {
            if let resList = presets["res"] as? [String] {
                state.screenResPresets = resList
            } else if let resList = presets["res"] as? [Any] {
                state.screenResPresets = resList.compactMap { $0 as? String }
            }
            if let fpsList = presets["fps"] as? [Any] {
                state.screenFpsPresets = fpsList.compactMap { pcIntValue($0) }
            }
            if let qualityList = presets["quality"] as? [String] {
                state.screenQualityPresets = qualityList
            } else if let qualityList = presets["quality"] as? [Any] {
                state.screenQualityPresets = qualityList.compactMap { $0 as? String }
            }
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
        if let generation = pcIntValue(root["generation"]) {
            state.generation = generation
        }
        if let title = root["title"] as? String {
            state.title = title
        }
        // v0.3.13 빌드 26 · PC v0.10.12 (`#890`) — `/state.error` (영상 재생 중 PC 가 알려 주는 문제).
        if let error = root["error"] as? String {
            state.stateError = error
        } else {
            state.stateError = ""
        }
        // v0.3.13 빌드 26 · PC v0.10.12 (`#890`) — `/state.shutdown`: `{left: N}` · `{left: 0, error: ".."}` · null.
        if let shutdown = root["shutdown"] as? [String: Any] {
            state.shutdownLeft = pcIntValue(shutdown["left"])
            let message = shutdown["error"] as? String ?? ""
            state.shutdownError = message.isEmpty ? nil : message
        } else {
            state.shutdownLeft = nil
            state.shutdownError = nil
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
        // v0.3.15 빌드 32 · PC v0.10.15 — 이 기기가 일시정지 상태인지(`/state.paused`).
        state.paused = root["paused"] as? Bool ?? false
        if let files = pcIntValue(root["files"]) {
            state.filesPort = max(0, files)
        }
        if let clips = pcIntValue(root["clips"]) {
            state.clipsTick = max(0, clips)
        }
        if let screen = root["screen"] as? [String: Any] {
            state.resting = screen["resting"] as? Bool ?? false
            state.streaming = screen["streaming"] as? Bool ?? true
            state.sleeping = screen["sleeping"] as? Bool ?? false
            state.rotate = pcIntValue(screen["rotate"]) ?? state.rotate
            state.captureSize = screen["capture"] as? String ?? ""
            state.streamSize = screen["stream"] as? String ?? ""
            state.fps = pcIntValue(screen["fps"]) ?? 0
            applyScreen(screen, to: &state)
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
            state.apiModes = pcIntValue(api["modes"]) ?? 0
            state.apiStats = pcIntValue(api["stats"]) ?? 0
            state.apiPower = pcIntValue(api["power"]) ?? 0
            state.apiOutside = pcIntValue(api["outside"]) ?? 0
            state.apiLeave = pcIntValue(api["leave"]) ?? 0
            state.apiBright = pcIntValue(api["bright"]) ?? 0
            state.apiCurrentURL = pcIntValue(api["current_url"]) ?? 0
            state.apiPrivacy = pcIntValue(api["privacy"]) ?? 0
            state.apiShutdown = pcIntValue(api["shutdown"]) ?? 0
            state.apiChat = pcIntValue(api["chat"]) ?? 0
            state.apiRecent = pcIntValue(api["recent"]) ?? 0
            state.apiDevices = pcIntValue(api["devices"]) ?? 0
        }
        if let source = root["source"] as? [String: Any] {
            state.sourceKind = source["kind"] as? String ?? ""
            state.sourceURL = source["url"] as? String ?? ""
            state.sourceHost = source["host"] as? String ?? ""
        }
        if let door = root["door"] as? [String: Any] {
            state.doorPhase = door["phase"] as? String ?? ""
            state.doorLeft = max(0, pcIntValue(door["left"]) ?? 0)
            state.doorMost = max(0, pcIntValue(door["most"]) ?? 0)
            state.doorCan = door["can"] as? Bool ?? false
            // v0.3.7 · PC v0.10.5 (규격 가) — can 이 false 인 까닭을 /state.door.why 로 즉시 받는다.
            state.doorWhy = (door["why"] as? String) ?? ""
            // v0.3.15 빌드 32 · PC v0.10.15 — 허용 작업 상태(`door.jobs = {on, folder, busy}` · 폴더는 이름만).
            if let jobs = door["jobs"] as? [String: Any] {
                state.doorJobs = parseDoorJobs(jobs)
                state.hasDoorJobs = true
            } else {
                state.doorJobs = PCDoorJobs()
                state.hasDoorJobs = false
            }
        } else {
            state.doorJobs = PCDoorJobs()
            state.hasDoorJobs = false
        }
        if let outside = root["outside"] as? [String: Any] {
            state.outsideLeft = max(0, pcIntValue(outside["left"]) ?? 0)
            state.outsideMost = max(0, pcIntValue(outside["most"]) ?? 0)
        }
        // v0.3.14 빌드 31 · PC v0.10.15 — `외부 연결` 접속 기기 목록(종류·연결 시각·조종 여부). 없으면 옛 PC → 빈 목록·-1.
        applyConnectedDevices(root: root,
                              door: root["door"] as? [String: Any],
                              outside: root["outside"] as? [String: Any],
                              to: &state)
        if let vod = root["vod"] as? [String: Any] {
            state.vodHLS = vod["hls"] as? String ?? ""
            state.vodGeneration = pcIntValue(vod["generation"]) ?? -1
            state.vodToken = vod["token"] as? String ?? ""
            state.vodStart = pcDoubleValue(vod["start"]) ?? 0
            state.vodMedia = pcDoubleValue(vod["media"]) ?? 0
            // v0.3.10 · PC v0.10.8 (클로드 #851 규격 나) — 끊긴 영상을 다시 잇는 중인지.
            state.vodMending = vod["mending"] as? Bool ?? false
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
        // v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — `/state.now`(지금 실제로 열린 영상). 멈추면 null.
        if let now = root["now"] as? [String: Any] {
            state.nowPlaying = PCNowPlaying(
                id: now["id"] as? String ?? "",
                title: now["title"] as? String ?? "",
                list: now["list"] as? String ?? "",
                index: pcIntValue(now["index"]) ?? -1,
                number: pcIntValue(now["number"]) ?? 0,
                count: pcIntValue(now["count"]) ?? 0
            )
        } else {
            state.nowPlaying = nil
        }
        // v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — `/state.chat`(한 줄 대화).
        if let chat = root["chat"] as? [String: Any] {
            state.chatState = PCChatState(
                open: chat["open"] as? Bool ?? false,
                room: chat["room"] as? String ?? "",
                n: pcIntValue(chat["n"]) ?? 0
            )
        } else {
            state.chatState = nil
        }
        return state
    }

    // MARK: - v0.3.14 빌드 31 · PC v0.10.15 — `외부 연결` 접속 기기 목록

    /// `/state` 의 root·door·outside 에서 접속 기기 목록을 찾아 읽는다.
    /// PC v0.10.15 규격은 `/state.door.devices` (`[{id, kind, name, since, seen, hand, jobs, state, me}]`)
    /// 이고, 그 밖에 `people`·`clients`·`viewers`·`connected` 같은 이름과 `{list:[...], count:N}` · 숫자만 꼴도
    /// 너그럽게 받는다. 토큰·주소 같은 민감한 값은 읽지 않는다.
    static func applyConnectedDevices(root: [String: Any], door: [String: Any]?, outside: [String: Any]?, to state: inout PCState) {
        var devices: [PCConnectedDevice] = []
        var count: Int? = nil
        var hasList = false
        let containers: [[String: Any]?] = [outside, door, root]
        for container in containers.compactMap({ $0 }) {
            let found = parseDeviceContainer(container)
            if found.hasList { hasList = true }
            if devices.isEmpty, !found.devices.isEmpty { devices = found.devices }
            if count == nil, let value = found.count { count = value }
        }
        state.connectedDevices = devices
        if let count = count {
            state.connectedDeviceCount = max(0, count)
        } else if !devices.isEmpty {
            state.connectedDeviceCount = devices.count
        } else if hasList {
            state.connectedDeviceCount = 0
        } else {
            state.connectedDeviceCount = -1
        }
    }

    private struct DeviceContainerResult {
        var devices: [PCConnectedDevice] = []
        var count: Int? = nil
        /// 목록 칸이 있었는지(비어 있는 목록 `[]` 도 `들어온 0대` 로 보여 준다).
        var hasList = false
    }

    private static func parseDeviceContainer(_ dict: [String: Any]) -> DeviceContainerResult {
        var result = DeviceContainerResult()
        let listKeys = ["devices", "people", "clients", "guests", "visitors", "viewers",
                        "connections", "sessions", "connected_devices", "connected"]
        for key in listKeys {
            guard let value = dict[key] else { continue }
            if let rows = value as? [[String: Any]] {
                result.hasList = true
                if result.devices.isEmpty { result.devices = parseDeviceRows(rows) }
                continue
            }
            if let nested = value as? [String: Any] {
                // `{"list": [...], "count": N}` 꼴
                for listKey in ["items", "list", "devices", "people", "rows", "all", "connected"] {
                    if let rows = nested[listKey] as? [[String: Any]] {
                        result.hasList = true
                        if result.devices.isEmpty { result.devices = parseDeviceRows(rows) }
                        break
                    }
                }
                if result.count == nil {
                    for countKey in ["count", "total", "n", "connected", "length"] {
                        if let value = strictDeviceCount(nested[countKey]) { result.count = value; break }
                    }
                }
                continue
            }
            if result.count == nil, let value = strictDeviceCount(value) { result.count = value }
        }
        // 따로 붙은 개수 칸(`device_count`·`people_count`·`looking` …).
        if result.count == nil {
            for key in ["device_count", "devices_count", "connected_count", "people_count",
                        "guest_count", "visitors_count", "looking", "viewers"] {
                if let value = strictDeviceCount(dict[key]) { result.count = value; break }
            }
        }
        return result
    }

    /// 개수 칸 — JSON 참/거짓은 개수로 보지 않는다(NSNumber 로도 보이기 때문).
    private static func strictDeviceCount(_ any: Any?) -> Int? {
        guard let any = any, !(any is Bool) else { return nil }
        if let number = any as? NSNumber { return max(0, number.intValue) }
        if let value = any as? Int { return max(0, value) }
        if let text = any as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    /// v0.3.15 빌드 32 — `/state.door.jobs`(또는 `POST /outside d=jobs_off` 답의 `jobs`)를 읽는다.
    static func parseDoorJobs(_ dict: [String: Any]) -> PCDoorJobs {
        PCDoorJobs(on: dict["on"] as? Bool ?? false,
                   folder: dict["folder"] as? String ?? "",
                   busy: dict["busy"] as? Bool ?? false)
    }

    /// v0.3.15 빌드 32 — `POST /outside d=device` 답의 `devices` 배열을 읽는다(같은 규격).
    static func parseConnectedDevices(_ any: Any?) -> [PCConnectedDevice]? {
        guard let rows = any as? [[String: Any]] else { return nil }
        return parseDeviceRows(rows)
    }

    static func parseDeviceRows(_ rows: [[String: Any]]) -> [PCConnectedDevice] {
        var result: [PCConnectedDevice] = []
        for (index, row) in rows.enumerated() {
            let rawId = deviceText(row["id"]) ?? deviceText(row["key"]) ?? deviceText(row["did"]) ?? ""
            let id = rawId.isEmpty ? "device-\(index)" : rawId
            let rawKind = deviceText(row["kind"]) ?? deviceText(row["type"]) ?? deviceText(row["what"])
                ?? deviceText(row["role"]) ?? deviceText(row["from"]) ?? deviceText(row["device"]) ?? ""
            let pretty = deviceText(row["kind_text"]) ?? deviceText(row["kind_label"]) ?? deviceText(row["label"])
                ?? deviceText(row["title"]) ?? deviceText(row["name"]) ?? ""
            var device = PCConnectedDevice(id: id, kindLabel: deviceKindLabel(rawKind: rawKind, pretty: pretty))
            device.displayName = deviceText(row["name"]) ?? ""
            // 연결 시각 (`v0.10.15` 규격: `since` = epoch 초, `seen` = 마지막으로 본 지 몇 초)
            for key in ["connected_at", "connectedAt", "since", "at", "first", "entered", "joined",
                        "time", "start", "from_time", "first_at"] {
                guard let value = row[key] else { continue }
                let parsed = deviceTime(value)
                if parsed.epoch > 0 || !parsed.text.isEmpty {
                    device.connectedAt = parsed.epoch
                    device.connectedText = parsed.text
                    break
                }
            }
            // 조종 **권한** — `v0.10.15` 규격 `hand: "control" | "view"` 과 참/거짓 값 모두.
            let handText = (deviceText(row["hand"]) ?? "").lowercased()
            device.controlling = deviceFlag(row["hand"]) ?? deviceFlag(row["controlling"]) ?? deviceFlag(row["control"])
                ?? deviceFlag(row["can_control"]) ?? deviceFlag(row["allowed"])
                ?? deviceFlag(row["has_control"]) ?? deviceFlag(row["joystick"]) ?? deviceFlag(row["controller"]) ?? false
            if handText == "control" || handText == "hand" || handText == "조종" || handText == "조종 허용" {
                device.controlling = true
            }
            device.viewOnlyHand = ["view", "look", "보기만", "보기"].contains(handText)
            if device.viewOnlyHand { device.controlling = false }
            let lowerKind = rawKind.lowercased()
            if !device.controlling && ["hand", "control", "web_hand", "web_control", "조종", "웹 조종"].contains(lowerKind) {
                device.controlling = true
            }
            // v0.3.15 빌드 32 — `using`: 지금 실제로 조종 중인지(권한 `hand` 와 다르다).
            device.using = deviceFlag(row["using"]) ?? deviceFlag(row["in_use"]) ?? deviceFlag(row["active"]) ?? false
            // 일시정지 여부 (`v0.10.15` 규격: `state: "on" | "paused"`)
            device.paused = deviceFlag(row["paused"]) ?? deviceFlag(row["pause"]) ?? deviceFlag(row["hold"])
                ?? deviceFlag(row["frozen"]) ?? false
            if !device.paused {
                let status = (deviceText(row["state"]) ?? deviceText(row["status"]) ?? "").lowercased()
                if ["paused", "pause", "hold", "stopped", "일시정지"].contains(status) { device.paused = true }
            }
            // v0.3.15 빌드 32 — 허용 작업([작업]) 켜짐 · 내 줄(`me`).
            device.jobs = deviceFlag(row["jobs"]) ?? false
            device.isMe = deviceFlag(row["me"]) ?? false
            result.append(device)
        }
        return result
    }

    private static func deviceText(_ any: Any?) -> String? {
        guard let any = any, !(any is Bool) else { return nil }
        if let text = any as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = any as? NSNumber { return number.stringValue }
        return nil
    }

    private static func deviceFlag(_ any: Any?) -> Bool? {
        guard let any = any else { return nil }
        if let flag = any as? Bool { return flag }
        if let number = any as? NSNumber { return number.intValue != 0 }
        if let text = any as? String {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "on", "yes", "y", "control", "hand": return true
            case "0", "false", "off", "no", "n", "", "view", "look": return false
            default: return nil
            }
        }
        return nil
    }

    private static func deviceKindLabel(rawKind: String, pretty: String) -> String {
        let key = rawKind.lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let mapped: String?
        switch key {
        case "app", "ios", "iphone", "ipad", "duckcast": mapped = "앱"
        case "web", "browser": mapped = "웹"
        case "look", "web_look", "review", "web_review", "viewer": mapped = "웹 검수"
        case "hand", "web_hand", "control", "web_control", "remote": mapped = "웹 조종"
        case "tv", "dlna", "browser_tv": mapped = "TV"
        case "pc", "windows": mapped = "PC"
        default: mapped = nil
        }
        if let label = mapped { return label }
        if !pretty.isEmpty { return pretty }
        if !rawKind.isEmpty { return rawKind }
        return "기기"
    }

    private static func deviceTime(_ any: Any) -> (epoch: Double, text: String) {
        if any is Bool { return (0, "") }
        if let number = any as? NSNumber {
            var value = number.doubleValue
            if value > 1_000_000_000_000 { value /= 1000 }   // 밀리초
            return value > 1_000_000_000 ? (value, "") : (0, "")
        }
        guard let raw = any as? String else { return (0, "") }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return (0, "") }
        if text.allSatisfy({ $0.isNumber }) {
            var value = Double(text) ?? 0
            if value > 1_000_000_000_000 { value /= 1000 }
            return value > 1_000_000_000 ? (value, "") : (0, "")
        }
        if text.contains("T") || text.contains("-") {
            let withFraction = ISO8601DateFormatter()
            withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFraction.date(from: text) { return (date.timeIntervalSince1970, "") }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = plain.date(from: text) { return (date.timeIntervalSince1970, "") }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            if let date = formatter.date(from: text) { return (date.timeIntervalSince1970, "") }
        }
        // 이미 사람이 읽는 시각(`01:42`·`01:42:10`).
        return (0, text)
    }
}

/// v0.9.0 `/windows` 응답의 창 한 칸 (v0.3.4 — 최대 4개 고르기: `sent` 자리·`sound` 소리 창).
struct PCWindow: Identifiable, Equatable {
    let id: String
    let name: String
    let title: String
    let small: Bool
    let now: Bool
    /// v0.10.3 — 지금 보내는 차례(1부터). 보내지 않는 창이면 nil.
    let sent: Int?
    /// v0.10.3 — 소리가 나는 창인지.
    let sound: Bool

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
                now: row["now"] as? Bool ?? false,
                sent: pcIntValue(row["sent"]),
                sound: row["sound"] as? Bool ?? false
            ))
        }
        return result
    }
}
