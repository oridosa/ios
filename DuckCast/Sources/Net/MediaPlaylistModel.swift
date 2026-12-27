import Foundation
import Combine

/// 사이드바의 **[영상 바로 재생 & 재생목록]** 카드가 쓰는 상태 그릇(v0.3.1).
///
/// PC 덕캐스트 v0.10.0 의 실제 구조(코드 확인):
/// - 8765(화면 서버): 모든 주소가 화면 PIN 세션 뒤에 있다. `/state` 는 PIN 이 없으면 401,
///   `POST /playlist` 는 `d=next|prev|ended` 만 받는다(지금 트는 목록을 넘기는 것만 — 목록 조회·추가는 없다).
///   링크를 틀어 달라고 보낼 수 있는 주소는 8765 에 없다. `vod.hls` 도 PIN 을 통과한 `/state.vod.hls` 로만 받는다.
/// - 8766(파일 서버, https): 재생목록 조회 `/files/api/playlists` 와 고치기 `/files/api/playlist`
///   (`do=add|play|next|prev` …)가 여기 있고, 8자리 파일 PIN 으로 로그인한 토큰이 필요하다.
///   재생목록 API 는 `_who`(로그인 확인)만 하고 자리(seat)는 차지하지 않는다.
///
/// 그래서 [바로 재생] 은: 8766 에 한 번 로그인(토큰은 키체인에 남아 다음부터 자동) →
/// 링크를 재생목록에 넣고(`do=add`) 곧바로 재생(`do=play`) → PC 가 링크를 HLS 조각으로 바꾸면
/// `DuckCastSession` 이 `/state.vod.hls` 를 `MediaPlayerController`(AVPlayer + AirPlay) 로 연다.
final class MediaPlaylistModel: ObservableObject {
    let client = FilesClient()

    @Published var configured = false
    @Published var loggedIn = false
    @Published var busy = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    @Published var playlists: [String] = []
    @Published var playlistName: String = ""
    @Published var items: [PlaylistItem] = []
    @Published var mark: String = ""
    @Published var now: PlaylistNow?
    @Published var playlistBusy = false

    private var configuredKey = ""

    var hostPort: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    private(set) var host = ""
    private(set) var port = 8766

    // MARK: - 준비 · 로그인

    /// 화면 연결에서 얻은 host 와 `/state.files` 포트(없으면 8766)로 파일 서버 주소를 잡는다.
    func prepare(host rawHost: String, port rawPort: Int) {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targetPort = rawPort > 0 ? rawPort : 8766
        let key = "\(trimmed):\(targetPort)"
        if configuredKey == key { return }
        configuredKey = key
        host = trimmed
        port = targetPort
        client.configure(host: trimmed, port: targetPort, seal: "")
        configured = true
        loggedIn = false
        playlists = []
        playlistName = ""
        items = []
        mark = ""
        now = nil
        errorMessage = nil
        statusMessage = nil
        if client.hasToken() {
            Task { [weak self] in await self?.refresh(silent: true) }
        }
    }

    /// 8자리 파일 PIN 으로 로그인한다. 로그인은 자리를 차지하지 않으므로 다른 기기(파일 화면)를 밀어내지 않는다.
    func connect(pin: String) async {
        let digits = String(pin.filter { $0.isNumber }.prefix(8))
        guard digits.count == 8 else {
            await MainActor.run { self.errorMessage = "파일 PIN 8자리를 넣어 주세요." }
            return
        }
        guard configured else {
            await MainActor.run { self.errorMessage = "먼저 PC 화면에 연결해 주세요." }
            return
        }
        await MainActor.run {
            self.busy = true
            self.errorMessage = nil
            self.statusMessage = "PC 파일 서버에 들어가는 중…"
        }
        do {
            try await client.login(pin: digits)
            await MainActor.run {
                self.loggedIn = true
                self.statusMessage = nil
            }
            await refresh()
        } catch {
            await MainActor.run {
                self.busy = false
                self.loggedIn = false
                self.statusMessage = nil
                self.errorMessage = self.describe(error)
            }
        }
    }

    /// 파일 QR(`https://host:port/#pin=8자리&fp=43자`)로 들어간다. 실패면 안내 문구를 돌려준다.
    func connectQR(_ raw: String) async -> String? {
        guard let connection = FileConnection.parseQR(raw) else {
            return "파일 주고받기 QR 코드가 아니에요. PC 덕캐스트의 [파일 주고받기] 탭에 있는 QR을 찍어 주세요."
        }
        configuredKey = "\(connection.host):\(connection.port)"
        host = connection.host
        port = connection.port
        client.configure(host: connection.host, port: connection.port, seal: connection.seal)
        configured = true
        await connect(pin: connection.pin)
        return nil
    }

    /// 다른 화면(파일 시트)에서 로그인해 키체인에 들어간 토큰을 다시 읽어 온다.
    func syncAndRefresh() async {
        guard configured else { return }
        client.reloadStoredToken()
        guard client.hasToken() else {
            await MainActor.run {
                if self.loggedIn {
                    self.loggedIn = false
                    self.playlists = []
                    self.items = []
                    self.mark = ""
                    self.now = nil
                }
            }
            return
        }
        await refresh(silent: true)
    }

    // MARK: - 재생목록

    private func describe(_ error: Error) -> String {
        if let files = error as? FilesClientError, let text = files.errorDescription {
            return text
        }
        return error.localizedDescription
    }

    private func apply(_ show: PlaylistShow) {
        playlists = show.lists
        if !show.name.isEmpty { playlistName = show.name }
        items = show.items
        mark = show.mark
        now = show.now
        playlistBusy = show.busy
    }

    func refresh(silent: Bool = false) async {
        guard configured, client.hasToken() else { return }
        await MainActor.run {
            if !self.busy { self.busy = true }
            if !silent { self.errorMessage = nil }
        }
        do {
            let show = try await client.playlists(name: playlistName)
            await MainActor.run {
                self.apply(show)
                self.loggedIn = true
                self.busy = false
                self.errorMessage = nil
            }
        } catch {
            await MainActor.run {
                self.busy = false
                if case FilesClientError.unauthorized = error {
                    self.loggedIn = false
                    self.errorMessage = "파일 PIN을 다시 넣어 주세요."
                } else if !silent {
                    self.errorMessage = self.describe(error)
                }
            }
        }
    }

    func selectPlaylist(_ name: String) async {
        await MainActor.run { self.playlistName = name }
        guard client.hasToken() else { return }
        do {
            let show = try await client.playlists(name: name)
            await MainActor.run { self.apply(show); self.errorMessage = nil }
        } catch {
            await MainActor.run {
                if case FilesClientError.unauthorized = error { self.loggedIn = false }
                self.errorMessage = self.describe(error)
            }
        }
    }

    private func act(_ body: [String: Any]) async {
        await MainActor.run {
            if !self.busy { self.busy = true }
            self.errorMessage = nil
        }
        do {
            let show = try await client.playlistAct(body)
            await MainActor.run {
                self.apply(show)
                self.busy = false
            }
        } catch {
            await MainActor.run {
                self.busy = false
                if case FilesClientError.unauthorized = error { self.loggedIn = false }
                self.errorMessage = self.describe(error)
            }
            if case FilesClientError.conflict = error {
                await refresh(silent: true)
            }
        }
    }

    func play(_ index: Int) async {
        await act(["do": "play", "name": playlistName, "index": index, "mark": mark])
    }

    func next() async {
        await act(["do": "next"])
    }

    func prev() async {
        await act(["do": "prev"])
    }

    // MARK: - 링크 바로 재생

    /// 링크를 지금 고른 재생목록(없으면 PC 기본 목록 '내 재생목록')에 넣고 곧바로 재생한다.
    /// 성공하면 PC 가 링크를 여는 중이고, 잠시 뒤 `/state.vod.hls` 로 AVPlayer 가 열린다.
    func playLink(url: String) async -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = URL(string: trimmed)?.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            await MainActor.run { self.errorMessage = "https:// 로 시작하는 영상 링크를 넣어 주세요." }
            return false
        }
        guard loggedIn || client.hasToken() else {
            await MainActor.run { self.errorMessage = "한 번만 8자리 파일 PIN(또는 QR)으로 연결하면 PC 에서 바로 틀어요." }
            return false
        }
        await MainActor.run {
            if !self.busy { self.busy = true }
            self.errorMessage = nil
            self.statusMessage = "PC 에 링크를 보내는 중…"
        }
        do {
            var added: PlaylistShow
            do {
                added = try await client.playlistAct(["do": "add", "name": playlistName, "url": trimmed])
            } catch FilesClientError.conflict {
                // 고른 목록이 PC 에서 바뀌었으면 PC 기본 목록으로 넣어 본다.
                added = try await client.playlistAct(["do": "add", "name": "", "url": trimmed])
            }
            guard !added.items.isEmpty else {
                throw FilesClientError.server(500, "재생목록에 넣지 못했어요. PC 재생목록 화면을 확인해 주세요.")
            }
            let name = added.name.isEmpty ? playlistName : added.name
            let index = added.items.count - 1      // 새 항목은 목록 맨 끝에 붙는다(PC playlist.py add).
            let played: PlaylistShow
            do {
                played = try await client.playlistAct(["do": "play", "name": name, "index": index, "mark": added.mark])
            } catch FilesClientError.conflict(let message) {
                await refresh(silent: true)
                throw FilesClientError.conflict(message.isEmpty ? "목록이 바뀌어요. 다시 눌러 주세요." : message)
            }
            await MainActor.run {
                self.apply(played)
                self.busy = false
                self.statusMessage = "PC 에서 영상을 여는 중…"
            }
            return true
        } catch {
            await MainActor.run {
                self.busy = false
                self.statusMessage = nil
                if case FilesClientError.unauthorized = error { self.loggedIn = false }
                self.errorMessage = self.describe(error)
            }
            return false
        }
    }

    func clearMessages() {
        errorMessage = nil
        statusMessage = nil
    }
}
