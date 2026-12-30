import Foundation
import Combine

struct SharePayload: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
}

/// 파일 주고받기(https 8766) 화면의 상태 그릇 — 파일 목록·받기·올리기·재생목록.
final class FilesModel: ObservableObject {
    let client = FilesClient()

    @Published var loggedIn = false
    @Published var host: String = ""
    @Published var port: Int = 8766
    @Published var busy = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    // 파일 목록
    @Published var dir: String = ""
    @Published var folder: String = ""
    @Published var items: [FileItem] = []
    @Published var more = false
    @Published var freeBytes: Int64 = 0
    @Published var uploadingName: String?
    @Published var uploadProgress: Double = 0
    @Published var downloadName: String?
    @Published var sharePayload: SharePayload?

    // 재생목록
    @Published var playlists: [String] = []
    @Published var playlistName: String = ""
    @Published var playlistItems: [PlaylistItem] = []
    @Published var playlistMark: String = ""
    @Published var playlistNow: PlaylistNow?
    @Published var playlistBusy = false

    private var configuredHost = ""
    /// v0.3.3 — PC 가 링크 제목을 찾는 중(`wait: true`)이면 3초마다 최대 1분간 다시 묻는다.
    private var waitTask: Task<Void, Never>?

    deinit {
        waitTask?.cancel()
    }

    var hostPort: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    var currentPath: String {
        dir.isEmpty ? folder : folder + " › " + dir.replacingOccurrences(of: "/", with: " › ")
    }

    private func setMessage(_ text: String?) {
        if Thread.isMainThread {
            statusMessage = text
        } else {
            DispatchQueue.main.async { [weak self] in self?.statusMessage = text }
        }
    }

    // MARK: - 준비·로그인

    /// 화면 연결에서 얻은 host 와 `/state.files` 포트로 서버 주소를 잡는다.
    /// 저장해 둔 토큰이 있으면 바로 들어가 보고, 아니면 PIN/QR 화면을 보여 준다.
    func prepare(host: String, port: Int, seal: String = "") {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targetPort = port > 0 ? port : 8766
        let changed = configuredHost != "\(trimmed):\(targetPort)"
        self.host = trimmed
        self.port = targetPort
        configuredHost = "\(trimmed):\(targetPort)"
        client.configure(host: trimmed, port: targetPort, seal: seal)
        if changed {
            loggedIn = false
            dir = ""
            folder = ""
            items = []
            playlists = []
            playlistItems = []
            playlistNow = nil
            errorMessage = nil
        }
        if client.hasToken() && !loggedIn {
            Task { [weak self] in
                await self?.enterWithSavedToken()
            }
        }
    }

    private func enterWithSavedToken() async {
        do {
            try await refreshDirectory(dir: "")
            await MainActor.run {
                self.loggedIn = true
                self.errorMessage = nil
            }
            await loadPlaylists(name: playlistName)
        } catch {
            await MainActor.run {
                self.loggedIn = false
                if case FilesClientError.unauthorized = error {
                    self.errorMessage = "파일 PIN을 다시 넣어 주세요."
                } else {
                    self.errorMessage = self.describe(error)
                }
            }
        }
    }

    /// 8자리 파일 PIN 으로 로그인. 성공이면 nil, 실패면 까닭 문구를 돌려준다(같은 문구를 errorMessage 에도 남긴다).
    @discardableResult
    func connect(pin: String, seal: String = "") async -> String? {
        let digits = String(pin.filter { $0.isNumber }.prefix(8))
        guard digits.count == 8 else {
            let message = "파일 PIN 8자리를 넣어 주세요."
            await MainActor.run { self.errorMessage = message }
            return message
        }
        await MainActor.run {
            self.busy = true
            self.errorMessage = nil
        }
        do {
            if !seal.isEmpty {
                client.configure(host: host, port: port, seal: seal)
            }
            try await client.login(pin: digits)
            try await refreshDirectory(dir: "")
            await MainActor.run {
                self.loggedIn = true
                self.busy = false
            }
            await loadPlaylists(name: playlistName)
            return nil
        } catch {
            let message = self.describe(error)
            await MainActor.run {
                self.busy = false
                self.loggedIn = false
                self.errorMessage = message
            }
            return message
        }
    }

    /// 파일 QR(`https://host:port/#pin=8자리&fp=...`)로 들어간다. 성공이면 nil, 실패면 까닭 문구.
    func connectQR(_ raw: String) async -> String? {
        guard let connection = FileConnection.parseQR(raw) else {
            return "파일 주고받기 QR 코드가 아니에요. PC 덕캐스트의 [파일 주고받기] 탭에 있는 QR을 찍어 주세요."
        }
        await MainActor.run {
            self.host = connection.host
            self.port = connection.port
            self.configuredHost = "\(connection.host):\(connection.port)"
        }
        client.configure(host: connection.host, port: connection.port, seal: connection.seal)
        // v0.3.7 — 실패 까닭을 그대로 돌려줘 스캐너 화면 위에 보여 줄 수 있게 한다(전에는 늘 nil 을 돌려줬다).
        return await connect(pin: connection.pin, seal: connection.seal)
    }

    /// 다른 기기가 파일 자리를 차지하고 있을 때 이 기기로 바꾼다.
    func takeSeat() async {
        await perform {
            try await self.client.takeSeat()
            try await self.refreshDirectory(dir: self.dir)
        }
    }

    func logout() {
        waitTask?.cancel()
        waitTask = nil
        Task { [weak self] in
            guard let self = self else { return }
            await MainActor.run {
                self.client.adoptToken(nil)
                self.loggedIn = false
                self.items = []
                self.playlists = []
                self.playlistItems = []
                self.playlistNow = nil
                self.dir = ""
            }
        }
    }

    // MARK: - 공통 수행

    private func describe(_ error: Error) -> String {
        if let files = error as? FilesClientError, let text = files.errorDescription {
            return text
        }
        return error.localizedDescription
    }

    private func perform(_ work: @escaping () async throws -> Void) async {
        await MainActor.run {
            if !self.busy { self.busy = true }
            self.errorMessage = nil
        }
        do {
            try await work()
            await MainActor.run {
                self.busy = false
            }
        } catch {
            await MainActor.run {
                self.busy = false
                switch error {
                case FilesClientError.unauthorized(let message):
                    self.loggedIn = false
                    self.errorMessage = message.isEmpty ? "파일 PIN을 다시 넣어 주세요." : message
                default:
                    self.errorMessage = self.describe(error)
                }
            }
        }
    }

    // MARK: - 파일 목록

    private func refreshDirectory(dir: String) async throws {
        let listing = try await client.list(dir: dir)
        await MainActor.run {
            self.dir = dir
            self.folder = listing.folder
            self.items = listing.items
            self.more = listing.more
            self.freeBytes = listing.free
        }
    }

    func open(dir: String) async {
        await perform {
            try await self.refreshDirectory(dir: dir)
        }
    }

    func refresh() async {
        guard loggedIn else { return }
        await perform {
            try await self.refreshDirectory(dir: self.dir)
        }
    }

    func goUp() async {
        guard !dir.isEmpty else { return }
        let parts = dir.split(separator: "/").map(String.init)
        let parent = parts.dropLast().joined(separator: "/")
        await open(dir: parent)
    }

    /// 파일을 받아 임시 폴더에 두고 공유 시트(파일에 저장)로 넘긴다.
    func download(_ item: FileItem) async {
        guard !item.isDir else { return }
        await MainActor.run {
            self.downloadName = item.name
            self.errorMessage = nil
        }
        do {
            let safeName = item.name.replacingOccurrences(of: "/", with: "_")
            let target = FileManager.default.temporaryDirectory
                .appendingPathComponent("duckcast-downloads", isDirectory: true)
                .appendingPathComponent(safeName)
            try await client.download(path: item.id, to: target)
            await MainActor.run {
                self.downloadName = nil
                self.sharePayload = SharePayload(url: target, name: item.name)
            }
        } catch {
            await MainActor.run {
                self.downloadName = nil
                switch error {
                case FilesClientError.unauthorized(let message):
                    self.loggedIn = false
                    self.errorMessage = message.isEmpty ? "파일 PIN을 다시 넣어 주세요." : message
                default:
                    self.errorMessage = self.describe(error)
                }
            }
        }
    }

    /// 고른 파일들을 지금 폴더로 올린다(한 번에 하나씩, 진행률 표시).
    func upload(urls: [URL]) async {
        for url in urls {
            let name = url.lastPathComponent
            await MainActor.run {
                self.uploadingName = name
                self.uploadProgress = 0
                self.errorMessage = nil
            }
            do {
                try await client.upload(fileURL: url, dir: dir) { value in
                    DispatchQueue.main.async { [weak self] in
                        self?.uploadProgress = value
                    }
                }
                await MainActor.run {
                    self.uploadingName = nil
                    self.uploadProgress = 0
                }
            } catch {
                await MainActor.run {
                    self.uploadingName = nil
                    self.uploadProgress = 0
                    switch error {
                    case FilesClientError.unauthorized(let message):
                        self.loggedIn = false
                        self.errorMessage = message.isEmpty ? "파일 PIN을 다시 넣어 주세요." : message
                    default:
                        self.errorMessage = self.describe(error)
                    }
                }
                return
            }
        }
        await refresh()
    }

    // MARK: - 바로 재생

    func playbackSource(for item: FileItem) -> FilePlaybackSource? {
        guard let token = client.token, !token.isEmpty else { return nil }
        return FilePlaybackSource(host: host, port: port, token: token, seal: client.currentSeal,
                                  path: item.id, name: item.name)
    }

    // MARK: - 재생목록

    private func apply(_ show: PlaylistShow, rescheduleWait: Bool = true) {
        playlists = show.lists
        if !show.name.isEmpty { playlistName = show.name }
        playlistItems = show.items
        playlistMark = show.mark
        playlistNow = show.now
        playlistBusy = show.busy
        if rescheduleWait { scheduleWaitPollIfNeeded() }
    }

    /// v0.3.3 · PC v0.10.2 — 링크 추가 뒤 제목을 찾는 중(`wait: true`)인 항목이 있으면
    /// 3초마다 최대 1분간 `GET /api/playlists` 를 다시 물어 제목을 갱신한다.
    private func scheduleWaitPollIfNeeded() {
        waitTask?.cancel()
        waitTask = nil
        guard playlistItems.contains(where: { $0.wait }), loggedIn else { return }
        let wanted = playlistName
        waitTask = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                guard let self = self else { return }
                guard let show = try? await self.client.playlists(name: wanted) else { continue }
                let done: Bool = await MainActor.run {
                    guard self.loggedIn, self.playlistName == wanted else { return true }
                    self.apply(show, rescheduleWait: false)
                    return !self.playlistItems.contains(where: { $0.wait })
                }
                if done { return }
            }
        }
    }

    func loadPlaylists(name: String? = nil) async {
        guard loggedIn else { return }
        let wanted = name ?? playlistName
        await perform {
            let show = try await self.client.playlists(name: wanted)
            await MainActor.run { self.apply(show) }
        }
    }

    func selectPlaylist(_ name: String) async {
        await MainActor.run { self.playlistName = name }
        await loadPlaylists(name: name)
    }

    private func act(_ body: [String: Any]) async {
        await perform {
            do {
                let show = try await self.client.playlistAct(body)
                await MainActor.run { self.apply(show) }
            } catch FilesClientError.conflict(let message) {
                // 그 사이 목록이 바뀌었으면 다시 불러온다.
                let show = try await self.client.playlists(name: self.playlistName)
                await MainActor.run {
                    self.apply(show)
                    self.statusMessage = message.isEmpty ? "목록이 바뀌어 새로 불러왔어요." : "목록이 바뀌어 새로 불러왔어요. " + message
                }
            }
        }
    }

    func createPlaylist(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await act(["do": "create", "name": trimmed])
    }

    func addURL(_ url: String) async {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await act(["do": "add", "name": playlistName, "url": trimmed])
    }

    func addFile(_ item: FileItem) async {
        guard !item.isDir else { return }
        await act(["do": "add", "name": playlistName, "path": item.id, "title": item.name])
    }

    func play(_ index: Int) async {
        await act(["do": "play", "name": playlistName, "index": index, "mark": playlistMark])
    }

    func remove(_ index: Int) async {
        await act(["do": "remove", "name": playlistName, "index": index, "mark": playlistMark])
    }

    func move(_ index: Int, by: Int) async {
        await act(["do": "move", "name": playlistName, "index": index, "by": by, "mark": playlistMark])
    }

    func next() async {
        await act(["do": "next"])
    }

    func prev() async {
        await act(["do": "prev"])
    }

    func clearMessages() {
        errorMessage = nil
        statusMessage = nil
    }
}
