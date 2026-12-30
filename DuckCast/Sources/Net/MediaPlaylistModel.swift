import Foundation
import Combine

/// 사이드바의 **[영상 바로 재생 & 재생목록]** 카드가 쓰는 상태 그릇(v0.3.2).
///
/// 두 가지 길을 둔다.
/// - **화면 PIN 길 (PC v0.10.1+, `/state.api.playlists == 1`)**: 8765 화면 서버의 `GET /api/playlists`·
///   `POST /api/playlist` 를 화면 PIN 쿠키(`duckcast_pin`)만으로 부른다. 8766 파일 서버도 8자리 파일 PIN 도
///   필요 없다(목록·추가·재생·삭제·순서·이전/다음). PC 파일(`path`)을 새로 넣는 것만 8766 에 남는다.
/// - **8766 파일 서버 길 (PC v0.10.0 이하 fallback)**: 재생목록 조회 `/files/api/playlists` 와 고치기
///   `/files/api/playlist` 에 8자리 파일 PIN 으로 로그인한 토큰이 필요하다(키체인 보관).
///
/// 어느 길이든 [바로 재생] 은: 링크를 재생목록에 넣고(`do=add`) 곧바로 재생(`do=play`) → PC 가 링크를 HLS 조각으로
/// 바꾸면 `DuckCastSession` 이 `/state.vod.hls` 를 `MediaPlayerController`(AVPlayer + AirPlay) 로 연다.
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

    /// v0.3.2 — true 면 8765 화면 PIN 길(PC v0.10.1 `api.playlists == 1`), false 면 8766 파일 서버 길.
    @Published var screenMode = false
    private var screenFetch: ((String) async throws -> PlaylistShow)?
    private var screenAct: (([String: Any]) async throws -> PlaylistShow)?
    /// v0.3.3 — 링크의 제목을 PC 가 찾는 동안(`wait: true`) 3초마다 최대 1분간 다시 물어본다.
    private var waitTask: Task<Void, Never>?

    private var configuredKey = ""

    deinit {
        waitTask?.cancel()
    }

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
    /// v0.3.7 — 성공이면 nil, 실패면 까닭 문구를 돌려준다(스캐너 화면 위에 보여 주려고).
    @discardableResult
    func connect(pin: String) async -> String? {
        let digits = String(pin.filter { $0.isNumber }.prefix(8))
        guard digits.count == 8 else {
            let message = "파일 PIN 8자리를 넣어 주세요."
            await MainActor.run { self.errorMessage = message }
            return message
        }
        guard configured else {
            let message = "먼저 PC 화면에 연결해 주세요."
            await MainActor.run { self.errorMessage = message }
            return message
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
            return nil
        } catch {
            let message = self.describe(error)
            await MainActor.run {
                self.busy = false
                self.loggedIn = false
                self.statusMessage = nil
                self.errorMessage = message
            }
            return message
        }
    }

    /// 파일 QR(`https://host:port/#pin=8자리&fp=43자`)로 들어간다. 성공이면 nil, 실패면 안내 문구.
    func connectQR(_ raw: String) async -> String? {
        guard let connection = FileConnection.parseQR(raw) else {
            return "파일 주고받기 QR 코드가 아니에요. PC 덕캐스트의 [파일 주고받기] 탭에 있는 QR을 찍어 주세요."
        }
        configuredKey = "\(connection.host):\(connection.port)"
        host = connection.host
        port = connection.port
        client.configure(host: connection.host, port: connection.port, seal: connection.seal)
        configured = true
        // v0.3.7 — 실패 까닭을 그대로 돌려줘 스캐너 화면 위에 보여 줄 수 있게 한다(전에는 늘 nil 을 돌려줬다).
        return await connect(pin: connection.pin)
    }

    /// 다른 화면(파일 시트)에서 로그인해 키체인에 들어간 토큰을 다시 읽어 온다.
    func syncAndRefresh() async {
        if screenMode {
            await refresh(silent: true)
            return
        }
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

    // MARK: - 화면 PIN 모드 (PC v0.10.1 · 8765 /api/playlists)

    /// `/state.api.playlists == 1` 이면 8766 로그인 없이 화면 PIN 쿠키만으로 재생목록을 쓴다.
    /// `fetch`/`act` 는 `DuckCastSession` 이 지금 연결·토큰으로 부른다.
    func useScreen(fetch: @escaping (String) async throws -> PlaylistShow,
                   act: @escaping ([String: Any]) async throws -> PlaylistShow) {
        screenFetch = fetch
        screenAct = act
        if screenMode { return }
        screenMode = true
        loggedIn = true
        busy = false
        errorMessage = nil
        statusMessage = nil
        Task { [weak self] in await self?.refresh() }
    }

    /// v0.3.3 — 지금 연결·PC 판에 맞는 길(8765 화면 PIN / 구버전 8766 파일)을 고른다.
    func prepareForScreenOrFiles(session: DuckCastSession) {
        guard let connection = session.connection else { return }
        if session.pcState.hasScreenPlaylistAPI {
            useScreen(
                fetch: { [weak session] name in
                    guard let session = session else { throw ScreenPlaylistError.notConnected }
                    return try await session.screenPlaylists(name: name)
                },
                act: { [weak session] body in
                    guard let session = session else { throw ScreenPlaylistError.notConnected }
                    return try await session.screenPlaylistAct(body)
                }
            )
        } else {
            useFiles()
            let port = session.pcState.filesPort > 0 ? session.pcState.filesPort : 8766
            prepare(host: connection.host, port: port)
        }
    }

    /// 옛 PC(v0.10.0 이하) 또는 화면 PIN 길이 사라지면 8766 파일 서버 길로 돌아간다.
    func useFiles() {
        waitTask?.cancel()
        waitTask = nil
        guard screenMode else { return }
        screenMode = false
        screenFetch = nil
        screenAct = nil
        loggedIn = false
        busy = false
        playlists = []
        playlistName = ""
        items = []
        mark = ""
        now = nil
        errorMessage = nil
        statusMessage = nil
        configured = false
        configuredKey = ""
    }

    // MARK: - 재생목록

    private func describe(_ error: Error) -> String {
        if let files = error as? FilesClientError, let text = files.errorDescription {
            return text
        }
        if let screen = error as? ScreenPlaylistError, let text = screen.errorDescription {
            return text
        }
        return error.localizedDescription
    }

    /// 409(목록이 그새 바뀜) 이면 PC 가 준 문구를, 아니면 nil 을 돌려준다.
    private func conflictMessage(_ error: Error) -> String? {
        if case FilesClientError.conflict(let message) = error { return message }
        if case ScreenPlaylistError.http(let code, let message) = error, code == 409 { return message }
        return nil
    }

    private func apply(_ show: PlaylistShow, rescheduleWait: Bool = true) {
        playlists = show.lists
        if !show.name.isEmpty { playlistName = show.name }
        items = show.items
        mark = show.mark
        now = show.now
        playlistBusy = show.busy
        if rescheduleWait { scheduleWaitPollIfNeeded() }
    }

    /// v0.3.3 · PC v0.10.2 — 링크를 넣은 뒤 PC 가 제목을 찾는 중(`wait: true`)이면
    /// 3초마다 최대 1분(20번) 다시 물어 제목을 자동으로 채운다.
    private func scheduleWaitPollIfNeeded() {
        waitTask?.cancel()
        waitTask = nil
        guard items.contains(where: { $0.wait }) else { return }
        let isScreen = screenMode
        waitTask = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                guard let self = self else { return }
                do {
                    let show: PlaylistShow
                    if isScreen {
                        guard let fetch = self.screenFetch else { return }
                        show = try await fetch(self.playlistName)
                    } else {
                        guard self.client.hasToken() else { return }
                        show = try await self.client.playlists(name: self.playlistName)
                    }
                    let done: Bool = await MainActor.run {
                        guard self.screenMode == isScreen else { return true }
                        self.apply(show, rescheduleWait: false)
                        return !self.items.contains(where: { $0.wait })
                    }
                    if done { return }
                } catch {
                    // 실패하면 다음 차례(3초 뒤)에 다시 묻는다.
                }
            }
        }
    }

    func refresh(silent: Bool = false) async {
        if screenMode {
            guard let fetch = screenFetch else { return }
            await MainActor.run {
                if !self.busy { self.busy = true }
                if !silent { self.errorMessage = nil }
            }
            do {
                let show = try await fetch(playlistName)
                await MainActor.run {
                    guard self.screenMode else { return }
                    self.apply(show)
                    self.busy = false
                    self.errorMessage = nil
                }
            } catch {
                await MainActor.run {
                    guard self.screenMode else { return }
                    self.busy = false
                    if !silent { self.errorMessage = self.describe(error) }
                }
            }
            return
        }
        guard configured, client.hasToken() else { return }
        await MainActor.run {
            if !self.busy { self.busy = true }
            if !silent { self.errorMessage = nil }
        }
        do {
            let show = try await client.playlists(name: playlistName)
            await MainActor.run {
                guard !self.screenMode else { return }
                self.apply(show)
                self.loggedIn = true
                self.busy = false
                self.errorMessage = nil
            }
        } catch {
            await MainActor.run {
                guard !self.screenMode else { return }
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
        if screenMode {
            guard let fetch = screenFetch else { return }
            do {
                let show = try await fetch(name)
                await MainActor.run {
                    guard self.screenMode else { return }
                    self.apply(show)
                    self.errorMessage = nil
                }
            } catch {
                await MainActor.run {
                    guard self.screenMode else { return }
                    self.errorMessage = self.describe(error)
                }
            }
            return
        }
        guard client.hasToken() else { return }
        do {
            let show = try await client.playlists(name: name)
            await MainActor.run {
                guard !self.screenMode else { return }
                self.apply(show)
                self.errorMessage = nil
            }
        } catch {
            await MainActor.run {
                guard !self.screenMode else { return }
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
        if screenMode {
            guard let actScreen = screenAct else {
                await MainActor.run { self.busy = false }
                return
            }
            do {
                let show = try await actScreen(body)
                await MainActor.run {
                    guard self.screenMode else { return }
                    self.apply(show)
                    self.busy = false
                }
            } catch {
                let message = self.describe(error)
                await MainActor.run {
                    guard self.screenMode else { return }
                    self.busy = false
                    self.errorMessage = message
                }
                if conflictMessage(error) != nil, let fetch = screenFetch {
                    // 409 — PC 가 준 error 문구는 그대로 둔 채 목록만 새로 받는다.
                    if let show = try? await fetch(playlistName) {
                        await MainActor.run {
                            guard self.screenMode else { return }
                            self.apply(show)
                            self.errorMessage = message
                        }
                    }
                }
            }
            return
        }
        do {
            let show = try await client.playlistAct(body)
            await MainActor.run {
                guard !self.screenMode else { return }
                self.apply(show)
                self.busy = false
            }
        } catch {
            await MainActor.run {
                guard !self.screenMode else { return }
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

    /// 목록에서 빼기(`do=remove`).
    func remove(_ index: Int) async {
        await act(["do": "remove", "name": playlistName, "index": index, "mark": mark])
    }

    /// 순서 바꾸기(`do=move`, by = -1 위 / +1 아래).
    func move(_ index: Int, by: Int) async {
        await act(["do": "move", "name": playlistName, "index": index, "by": by, "mark": mark])
    }

    // MARK: - 링크 바로 재생

    /// 링크를 지금 고른 재생목록(없으면 PC 기본 목록 '내 재생목록')에 넣고 곧바로 재생한다.
    /// 성공하면 PC 가 링크를 여는 중이고, 잠시 뒤 `/state.vod.hls` 로 AVPlayer 가 열린다.
    /// `clipId` — PC 클립보드 항목 번호(`POST /api/playlist` 의 `clip` 필드, PC v0.10.2).
    func playLink(url: String, clipId: String? = nil) async -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = URL(string: trimmed)?.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            await MainActor.run { self.errorMessage = "https:// 로 시작하는 영상 링크를 넣어 주세요." }
            return false
        }
        let isScreen = screenMode
        if !isScreen {
            guard loggedIn || client.hasToken() else {
                await MainActor.run { self.errorMessage = "한 번만 8자리 파일 PIN(또는 QR)으로 연결하면 PC 에서 바로 틀어요." }
                return false
            }
        }
        let filesClient = client
        let screenActClosure = screenAct
        let perform: ([String: Any]) async throws -> PlaylistShow = { body in
            if isScreen, let screenActClosure = screenActClosure {
                return try await screenActClosure(body)
            }
            return try await filesClient.playlistAct(body)
        }
        await MainActor.run {
            if !self.busy { self.busy = true }
            self.errorMessage = nil
            self.statusMessage = "PC 에 링크를 보내는 중…"
        }
        do {
            var addBody: [String: Any] = ["do": "add", "name": playlistName]
            if let clipId = clipId, isScreen {
                addBody["clip"] = clipId
            } else {
                addBody["url"] = trimmed
            }
            var added: PlaylistShow
            do {
                added = try await perform(addBody)
            } catch {
                // 고른 목록이 PC 에서 바뀌었으면 PC 기본 목록으로 넣어 본다.
                guard conflictMessage(error) != nil else { throw error }
                addBody["name"] = ""
                added = try await perform(addBody)
            }
            guard !added.items.isEmpty else {
                throw ScreenPlaylistError.http(500, "재생목록에 넣지 못했어요. PC 재생목록 화면을 확인해 주세요.")
            }
            let name = added.name.isEmpty ? playlistName : added.name
            let index = added.items.count - 1      // 새 항목은 목록 맨 끝에 붙는다(PC playlist_api add).
            let played: PlaylistShow
            do {
                played = try await perform(["do": "play", "name": name, "index": index, "mark": added.mark])
            } catch {
                if let conflict = conflictMessage(error) {
                    await refresh(silent: true)
                    throw ScreenPlaylistError.http(409, conflict.isEmpty ? "목록이 바뀌어요. 다시 눌러 주세요." : conflict)
                }
                throw error
            }
            await MainActor.run {
                guard self.screenMode == isScreen else { return }
                self.apply(played)
                self.busy = false
                self.statusMessage = "PC 에서 영상을 여는 중…"
            }
            return true
        } catch {
            await MainActor.run {
                self.busy = false
                self.statusMessage = nil
                if case FilesClientError.unauthorized = error, !self.screenMode { self.loggedIn = false }
                self.errorMessage = self.describe(error)
            }
            return false
        }
    }

    /// 클립보드 항목을 재생하지 않고 지금 고른 재생목록에만 넣는다(PC v0.10.2 `clip` 필드).
    func addClipToPlaylist(clipId: String, fallbackURL: String) async -> Bool {
        await MainActor.run {
            if !self.busy { self.busy = true }
            self.errorMessage = nil
        }
        if screenMode {
            guard let actScreen = screenAct else {
                await MainActor.run { self.busy = false }
                return false
            }
            do {
                var show: PlaylistShow
                do {
                    show = try await actScreen(["do": "add", "name": playlistName, "clip": clipId])
                } catch let first {
                    guard conflictMessage(first) != nil else { throw first }
                    show = try await actScreen(["do": "add", "name": "", "clip": clipId])
                }
                await MainActor.run {
                    guard self.screenMode else { return }
                    self.apply(show)
                    self.busy = false
                    self.statusMessage = "재생목록에 넣었어요."
                }
                return true
            } catch {
                await MainActor.run {
                    guard self.screenMode else { return }
                    self.busy = false
                    self.statusMessage = nil
                    self.errorMessage = self.describe(error)
                }
                return false
            }
        }
        await act(["do": "add", "name": playlistName, "url": fallbackURL])
        return await MainActor.run { self.errorMessage == nil }
    }

    func clearMessages() {
        errorMessage = nil
        statusMessage = nil
    }
}
